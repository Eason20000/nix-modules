import argparse
import ipaddress
import json
import os
import re
import threading
import time
from datetime import datetime
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
from urllib.parse import parse_qs, urlparse

try:
    from zoneinfo import ZoneInfo
except ImportError:  # pragma: no cover - Python 3.9+ always has it
    ZoneInfo = None

MAC_RE = re.compile(r"^[0-9a-f]{2}(?::[0-9a-f]{2}){5}$")
HOSTNAME_RE = re.compile(r"[^A-Za-z0-9-]+")
REGISTRATION_TTL = 120.0

CONFIG = {}
STATE_DIR = "/run/mcAnMuXi-netboot"
FORCE_FILE = ""
REGISTRATIONS = {}
FORCE = {}
LOCK = threading.Lock()


def normalize_mac(value):
    value = value.strip().lower().replace("-", ":")
    return value if MAC_RE.match(value) else None


def normalize_macs(values):
    if isinstance(values, str):
        values = re.split(r"[,\s]+", values)
    result = []
    for value in values or []:
        mac = normalize_mac(str(value))
        if mac and mac not in result:
            result.append(mac)
    return result


def hostname_for_macs(macs):
    mac_set = set(macs)
    for name, machine_macs in CONFIG.get("machines", {}).items():
        if mac_set & set(normalize_macs(machine_macs)):
            return sanitize_hostname(name)
    if macs:
        suffix = sorted(macs)[0].replace(":", "")[-6:]
    else:
        suffix = "000000"
    return f"mcAnMuXi-{suffix}"


def sanitize_hostname(name):
    name = HOSTNAME_RE.sub("-", str(name)).strip("-")
    return name[:63] or "mcAnMuXi-000000"


def now_in_tz(tz_name):
    if ZoneInfo is not None:
        try:
            return datetime.now(ZoneInfo(tz_name))
        except Exception:
            pass
    return datetime.now().astimezone()


def parse_clock(value):
    hours, minutes = str(value).split(":", 1)
    return int(hours) * 60 + int(minutes)


def match_time(spec, now_ts):
    tz_name = spec.get("tz") or "Asia/Shanghai"
    now = now_in_tz(tz_name)
    weekdays = spec.get("weekdays") or [1, 2, 3, 4, 5, 6, 7]
    if now.isoweekday() not in weekdays:
        return False
    start = parse_clock(spec.get("start", "00:00"))
    end = parse_clock(spec.get("end", "23:59"))
    current = now.hour * 60 + now.minute
    if start == end:
        return True
    if start < end:
        return start <= current < end
    return current >= start or current < end


def match_node(node, macs, now_ts):
    if not isinstance(node, dict):
        return False
    wanted_macs = normalize_macs(node.get("macs") or [])
    if wanted_macs and not (set(wanted_macs) & set(macs)):
        return False
    any_nodes = node.get("any") or []
    if any_nodes and not any(match_node(child, macs, now_ts) for child in any_nodes):
        return False
    all_nodes = node.get("all") or []
    if all_nodes and not all(match_node(child, macs, now_ts) for child in all_nodes):
        return False
    negated = node.get("not")
    if negated is not None and match_node(negated, macs, now_ts):
        return False
    time_spec = node.get("time")
    if time_spec is not None and not match_time(time_spec, now_ts):
        return False
    return True


def load_force():
    try:
        with open(FORCE_FILE, encoding="utf-8") as handle:
            data = json.load(handle)
    except (FileNotFoundError, json.JSONDecodeError, OSError):
        return
    if not isinstance(data, dict):
        return
    now = time.time()
    for raw_mac, raw_expiry in data.items():
        mac = normalize_mac(str(raw_mac))
        if not mac:
            continue
        try:
            expiry = float(raw_expiry or 0)
        except (TypeError, ValueError):
            expiry = 0
        if expiry == 0 or expiry > now:
            FORCE[mac] = expiry


def save_force_locked():
    os.makedirs(STATE_DIR, exist_ok=True)
    tmp = f"{FORCE_FILE}.tmp"
    with open(tmp, "w", encoding="utf-8") as handle:
        json.dump(FORCE, handle, sort_keys=True, indent=2)
    os.replace(tmp, FORCE_FILE)


def prune_force_locked(now_ts):
    expired = [mac for mac, expiry in FORCE.items() if expiry and expiry <= now_ts]
    if expired:
        for mac in expired:
            FORCE.pop(mac, None)
        save_force_locked()


def decide(macs):
    hostname = hostname_for_macs(macs)
    mac_set = set(macs)
    with LOCK:
        now_ts = time.time()
        prune_force_locked(now_ts)
        forced = [mac for mac in mac_set if mac in FORCE]
        if forced:
            for mac in forced:
                FORCE.pop(mac, None)
            save_force_locked()
            action = "netboot"
            reason = "force-next-boot"
        else:
            action = None
            reason = "default"
            for index, rule in enumerate(CONFIG.get("rules", [])):
                if match_node(rule.get("match", {}), macs, now_ts):
                    action = rule.get("action", CONFIG.get("defaultAction", "menu"))
                    label = rule.get("name") or ""
                    reason = f"rule[{index}]" + (f":{label}" if label else "")
                    break
            if action is None:
                action = CONFIG.get("defaultAction", "menu")
    print(
        f"decide macs={','.join(macs) or '-'} hostname={hostname} action={action} reason={reason}",
        flush=True,
    )
    return hostname, action, reason


def boot_script_lines(hostname):
    server = CONFIG["serverAddress"]
    port = CONFIG["httpPort"]
    base = CONFIG.get("kernelCmdline", "").strip()
    cmdline = f"{base} mcAnMuXi.hostname={hostname}".strip()
    return [
        f"kernel --name kernel http://{server}:{port}/bzImage",
        f"initrd --name initrd0 http://{server}:{port}/initrd",
        f"boot kernel initrd=initrd0 {cmdline}",
    ]


def ipxe_script(hostname, action):
    if action == "local":
        return "\n".join(
            [
                "#!ipxe",
                "echo Continuing UEFI boot order...",
                "exit",
                "",
            ]
        )
    if action == "netboot":
        return "\n".join(
            [
                "#!ipxe",
                f"echo mcAnMuXi: booting NixOS netboot ({hostname})...",
                *boot_script_lines(hostname),
                "echo mcAnMuXi: kernel boot failed",
                "sleep 3",
                "exit",
                "",
            ]
        )
    timeout_ms = int(float(CONFIG.get("menuTimeout", 10)) * 1000)
    return "\n".join(
        [
            "#!ipxe",
            f"menu MC An Mu Xi netboot - {hostname}",
            "item netboot Boot NixOS netboot (SSH + desktop)",
            "item local Continue UEFI boot order",
            f"choose --default local --timeout {timeout_ms} action && goto ${{action}} || goto local",
            ":netboot",
            f"echo mcAnMuXi: booting NixOS netboot ({hostname})...",
            *boot_script_lines(hostname),
            "echo mcAnMuXi: kernel boot failed",
            "goto local",
            ":local",
            "echo Continuing UEFI boot order...",
            "exit",
            "",
        ]
    )


def clients_payload():
    now_ts = time.time()
    with LOCK:
        stale = [
            boot_id
            for boot_id, client in REGISTRATIONS.items()
            if now_ts - client["last_seen"] > REGISTRATION_TTL
        ]
        for boot_id in stale:
            REGISTRATIONS.pop(boot_id, None)
        clients = []
        for client in REGISTRATIONS.values():
            item = dict(client)
            item["age"] = round(max(0.0, now_ts - client["last_seen"]), 1)
            clients.append(item)
    clients.sort(key=lambda item: (item.get("hostname", ""), item.get("boot_id", "")))
    return {"clients": clients}


class Handler(BaseHTTPRequestHandler):
    server_version = "mcAnMuXi-netboot"

    def log_message(self, fmt, *args):
        print(f"{self.address_string()} - {fmt % args}", flush=True)

    def send_body(self, status, body, content_type="text/plain; charset=utf-8"):
        data = body.encode("utf-8") if isinstance(body, str) else body
        self.send_response(status)
        self.send_header("Content-Type", content_type)
        self.send_header("Content-Length", str(len(data)))
        self.send_header("Cache-Control", "no-store")
        self.end_headers()
        self.wfile.write(data)

    def send_json(self, status, payload):
        self.send_body(status, json.dumps(payload), "application/json")

    def is_local(self):
        return self.client_address[0].startswith("127.")

    def read_body(self, limit=65536):
        length = int(self.headers.get("Content-Length", "0") or 0)
        if length < 0 or length > limit:
            return None
        return self.rfile.read(length)

    def do_GET(self):
        parsed = urlparse(self.path)
        if parsed.path == "/health":
            self.send_json(200, {"ok": True})
            return
        if parsed.path == "/decide.ipxe":
            params = parse_qs(parsed.query)
            macs = []
            for key, values in params.items():
                if key.startswith("mac") and key[3:].isdigit():
                    macs.extend(normalize_macs(values))
                elif key == "macs":
                    macs.extend(normalize_macs(values))
            macs = sorted(set(macs))
            hostname, action, _reason = decide(macs)
            self.send_body(200, ipxe_script(hostname, action))
            return
        if parsed.path == "/v1/clients":
            if not self.is_local():
                self.send_json(403, {"error": "local access only"})
                return
            self.send_json(200, clients_payload())
            return
        self.send_json(404, {"error": "not found"})

    def do_POST(self):
        parsed = urlparse(self.path)
        if parsed.path == "/v1/register":
            body = self.read_body()
            if body is None:
                self.send_json(400, {"error": "invalid body"})
                return
            try:
                form = parse_qs(body.decode("utf-8"), keep_blank_values=True)
            except UnicodeDecodeError:
                self.send_json(400, {"error": "invalid encoding"})
                return

            def one(name):
                values = form.get(name) or [""]
                return values[0]

            hostname = sanitize_hostname(one("hostname") or "mcAnMuXi-unknown")
            boot_id = one("boot_id").strip()[:128] or f"{hostname}:{time.time()}"
            macs = sorted(set(normalize_macs(one("macs"))))
            ips = []
            for raw_ip in re.split(r"[,\s]+", one("ips")):
                if not raw_ip:
                    continue
                try:
                    parsed_ip = ipaddress.ip_address(raw_ip)
                except ValueError:
                    continue
                if not isinstance(parsed_ip, ipaddress.IPv4Address):
                    continue
                ip = str(parsed_ip)
                if ip not in ips:
                    ips.append(ip)
            if not macs:
                self.send_json(400, {"error": "no valid MAC address"})
                return
            now_ts = time.time()
            with LOCK:
                previous = REGISTRATIONS.get(boot_id)
                REGISTRATIONS[boot_id] = {
                    "hostname": hostname,
                    "boot_id": boot_id,
                    "macs": macs,
                    "ips": ips,
                    "first_seen": previous["first_seen"] if previous else now_ts,
                    "last_seen": now_ts,
                }
            print(
                f"register hostname={hostname} boot_id={boot_id} ips={','.join(ips) or '-'} macs={','.join(macs)}",
                flush=True,
            )
            self.send_json(200, {"ok": True, "hostname": hostname})
            return

        if parsed.path == "/v1/force":
            if not self.is_local():
                self.send_json(403, {"error": "local access only"})
                return
            body = self.read_body()
            if body is None:
                self.send_json(400, {"error": "invalid body"})
                return
            try:
                payload = json.loads(body.decode("utf-8") or "{}")
            except (UnicodeDecodeError, json.JSONDecodeError):
                self.send_json(400, {"error": "invalid JSON"})
                return
            macs = normalize_macs(payload.get("macs") or [])
            if not macs:
                self.send_json(400, {"error": "no valid MAC address"})
                return
            try:
                ttl = float(payload.get("ttl", 600))
            except (TypeError, ValueError):
                ttl = 600.0
            expiry = time.time() + ttl if ttl > 0 else 0.0
            with LOCK:
                for mac in macs:
                    FORCE[mac] = expiry
                save_force_locked()
            print(
                f"force-next-boot macs={','.join(macs)} ttl={ttl:g}",
                flush=True,
            )
            self.send_json(200, {"ok": True, "macs": macs, "expiry": expiry})
            return

        self.send_json(404, {"error": "not found"})


def main():
    global CONFIG, STATE_DIR, FORCE_FILE
    parser = argparse.ArgumentParser(description="mcAnMuXi netboot boot control server")
    parser.add_argument("--config", default="/etc/mcAnMuXi-netboot/config.json")
    parser.add_argument("--state-dir", default="/run/mcAnMuXi-netboot")
    args = parser.parse_args()

    with open(args.config, encoding="utf-8") as handle:
        CONFIG = json.load(handle)
    STATE_DIR = args.state_dir
    FORCE_FILE = os.path.join(STATE_DIR, "force.json")
    os.makedirs(STATE_DIR, exist_ok=True)
    load_force()

    server = ThreadingHTTPServer(("0.0.0.0", int(CONFIG["controlPort"])), Handler)
    server.daemon_threads = True
    print(
        f"serving mcAnMuXi netboot control on 0.0.0.0:{CONFIG['controlPort']} "
        f"(server {CONFIG['serverAddress']})",
        flush=True,
    )
    try:
        server.serve_forever()
    except KeyboardInterrupt:
        pass
    finally:
        server.server_close()


if __name__ == "__main__":
    main()
