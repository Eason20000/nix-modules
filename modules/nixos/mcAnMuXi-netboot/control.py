import argparse
import hashlib
import ipaddress
import json
import os
import re
import threading
import time
import uuid
from datetime import datetime
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
from urllib.parse import parse_qs, urlparse

try:
    from zoneinfo import ZoneInfo
except ImportError:  # pragma: no cover - Python 3.9+ always has it
    ZoneInfo = None

MAC_RE = re.compile(r"^[0-9a-f]{2}(?::[0-9a-f]{2}){5}$")
ALIAS_RE = re.compile(r"^[A-Za-z0-9](?:[A-Za-z0-9-]{0,61}[A-Za-z0-9])?$")
REGISTRATION_TTL = 120.0

CONFIG = {}
STATE_DIR = "/var/lib/mcAnMuXi-netboot/state"
HOSTS_FILE = ""
FORCE_FILE = ""
HOSTS = {"version": 1, "hosts": {}, "conflicts": []}
MAC_INDEX = {}
REGISTRATIONS = {}
FORCE = {}
LOCK = threading.Lock()


class ApiError(Exception):
    def __init__(self, status, message):
        super().__init__(message)
        self.status = status
        self.message = message


def normalize_mac(value):
    value = str(value).strip().lower().replace("-", ":")
    if not MAC_RE.match(value):
        return None
    if value == "00:00:00:00:00:00":
        return None
    return value


def normalize_macs(values):
    if isinstance(values, str):
        values = re.split(r"[,\s]+", values)
    result = []
    for value in values or []:
        mac = normalize_mac(value)
        if mac and mac not in result:
            result.append(mac)
    return result


def strict_macs(values, field):
    if values is None:
        return []
    if isinstance(values, str):
        values = re.split(r"[,\s]+", values)
    if not isinstance(values, list):
        raise ApiError(400, f"{field} must be a list of MAC addresses")
    result = []
    for value in values:
        if value is None or str(value).strip() == "":
            continue
        mac = normalize_mac(value)
        if not mac:
            raise ApiError(400, f"invalid MAC address in {field}: {value!r}")
        if mac not in result:
            result.append(mac)
    return result


def normalize_alias(value):
    if value is None:
        return None
    name = str(value).strip()
    if not name:
        return None
    if not ALIAS_RE.match(name):
        raise ApiError(
            400,
            "alias must be 1-63 hostname-safe characters (letters, digits, hyphen) "
            "and must not start or end with a hyphen",
        )
    return name


def empty_hosts():
    return {"version": 1, "hosts": {}, "conflicts": []}


def backup_corrupt_file(path):
    try:
        os.replace(path, f"{path}.corrupt.{int(time.time())}")
    except OSError as exc:
        print(f"warning: could not back up corrupt state {path}: {exc}", flush=True)


def rebuild_index_locked():
    MAC_INDEX.clear()
    seen_aliases = {}
    for host_id, host in HOSTS["hosts"].items():
        cleaned = []
        for mac in sorted(set(normalize_macs(host.get("macs") or []))):
            owner = MAC_INDEX.get(mac)
            if owner and owner != host_id:
                print(
                    f"warning: duplicate MAC {mac} on {host_id} and {owner}; keeping {owner}",
                    flush=True,
                )
                continue
            MAC_INDEX[mac] = host_id
            cleaned.append(mac)
        host["macs"] = cleaned
        alias = host.get("alias")
        if alias:
            key = alias.lower()
            owner = seen_aliases.get(key)
            if owner and owner != host_id:
                print(
                    f"warning: duplicate alias {alias!r} on {host_id} and {owner}; clearing {host_id}",
                    flush=True,
                )
                host["alias"] = None
            else:
                seen_aliases[key] = host_id


def load_hosts_locked():
    global HOSTS
    try:
        with open(HOSTS_FILE, encoding="utf-8") as handle:
            data = json.load(handle)
    except FileNotFoundError:
        HOSTS = empty_hosts()
        return
    except (json.JSONDecodeError, OSError) as exc:
        print(f"warning: cannot read host database {HOSTS_FILE}: {exc}", flush=True)
        backup_corrupt_file(HOSTS_FILE)
        HOSTS = empty_hosts()
        return

    if not isinstance(data, dict) or not isinstance(data.get("hosts"), dict):
        print(f"warning: invalid host database {HOSTS_FILE}; resetting", flush=True)
        backup_corrupt_file(HOSTS_FILE)
        HOSTS = empty_hosts()
        return

    hosts = {}
    for host_id, raw in data["hosts"].items():
        if not isinstance(raw, dict) or not isinstance(host_id, str):
            continue
        try:
            alias = normalize_alias(raw.get("alias")) if raw.get("alias") else None
        except ApiError:
            alias = None
        now = time.time()
        hosts[host_id] = {
            "host_id": host_id,
            "macs": sorted(set(normalize_macs(raw.get("macs") or []))),
            "alias": alias,
            "created_at": raw.get("created_at") or now,
            "updated_at": raw.get("updated_at") or raw.get("created_at") or now,
        }

    conflicts = []
    for raw in data.get("conflicts") or []:
        if not isinstance(raw, dict):
            continue
        host_ids = sorted({str(item) for item in raw.get("host_ids") or []})
        macs = sorted(set(normalize_macs(raw.get("macs") or [])))
        if len(host_ids) < 2:
            continue
        conflict_id = conflict_id_for(host_ids, macs)
        conflicts.append(
            {
                "id": conflict_id,
                "host_ids": host_ids,
                "macs": macs,
                "source": str(raw.get("source") or ""),
                "last_boot_id": raw.get("last_boot_id"),
                "first_seen": raw.get("first_seen") or time.time(),
                "last_seen": raw.get("last_seen") or raw.get("first_seen") or time.time(),
                "count": int(raw.get("count") or 1),
            }
        )
    HOSTS = {"version": 1, "hosts": hosts, "conflicts": conflicts}
    rebuild_index_locked()


def atomic_write_json(path, payload):
    os.makedirs(STATE_DIR, exist_ok=True)
    tmp = f"{path}.tmp.{os.getpid()}"
    with open(tmp, "w", encoding="utf-8") as handle:
        json.dump(payload, handle, sort_keys=True, indent=2)
        handle.write("\n")
        handle.flush()
        os.fsync(handle.fileno())
    os.replace(tmp, path)


def save_hosts_locked():
    atomic_write_json(HOSTS_FILE, HOSTS)


def seed_hosts_if_needed_locked():
    if os.path.exists(HOSTS_FILE):
        return
    now = time.time()
    for name, raw_macs in sorted(CONFIG.get("machines", {}).items()):
        try:
            alias = normalize_alias(name)
        except ApiError:
            print(f"warning: ignoring invalid seed machine alias {name!r}", flush=True)
            continue
        macs = [
            mac
            for mac in sorted(set(normalize_macs(raw_macs or [])))
            if mac not in MAC_INDEX
        ]
        if not alias or not macs:
            continue
        host_id = uuid.uuid4().hex
        HOSTS["hosts"][host_id] = {
            "host_id": host_id,
            "macs": macs,
            "alias": alias,
            "created_at": now,
            "updated_at": now,
        }
        for mac in macs:
            MAC_INDEX[mac] = host_id
    save_hosts_locked()


def conflict_id_for(host_ids, macs):
    payload = ",".join(sorted(host_ids)) + "|" + ",".join(sorted(macs))
    return hashlib.sha256(payload.encode("utf-8")).hexdigest()[:12]


def record_conflict_locked(host_ids, macs, source, boot_id):
    host_ids = sorted(set(host_ids))
    macs = sorted(set(macs))
    conflict_id = conflict_id_for(host_ids, macs)
    for conflict in HOSTS["conflicts"]:
        if conflict["id"] == conflict_id:
            conflict["last_seen"] = time.time()
            conflict["count"] = int(conflict.get("count") or 0) + 1
            conflict["source"] = source
            conflict["last_boot_id"] = boot_id
            return
    now = time.time()
    HOSTS["conflicts"].append(
        {
            "id": conflict_id,
            "host_ids": host_ids,
            "macs": macs,
            "source": source,
            "last_boot_id": boot_id,
            "first_seen": now,
            "last_seen": now,
            "count": 1,
        }
    )
    print(
        f"conflict: MACs {','.join(macs)} match multiple hosts "
        f"{','.join(host_ids)} from {source}; not merging automatically",
        flush=True,
    )


def prune_conflicts_locked():
    kept = []
    for conflict in HOSTS["conflicts"]:
        owners = {
            MAC_INDEX[mac]
            for mac in conflict.get("macs", [])
            if mac in MAC_INDEX
        }
        existing = {
            host_id
            for host_id in conflict.get("host_ids", [])
            if host_id in HOSTS["hosts"]
        }
        if len(owners | existing) >= 2:
            kept.append(conflict)
    HOSTS["conflicts"] = kept


def assign_macs_locked(macs, source, boot_id):
    macs = sorted(set(macs))
    if not macs:
        return None, [], False
    matched = sorted({MAC_INDEX[mac] for mac in macs if mac in MAC_INDEX})
    new_macs = [mac for mac in macs if mac not in MAC_INDEX]

    if not matched:
        host_id = uuid.uuid4().hex
        now = time.time()
        HOSTS["hosts"][host_id] = {
            "host_id": host_id,
            "macs": macs,
            "alias": None,
            "created_at": now,
            "updated_at": now,
        }
        for mac in macs:
            MAC_INDEX[mac] = host_id
        print(
            f"created host {host_id} from {source} macs={','.join(macs)}",
            flush=True,
        )
        return host_id, [], True

    if len(matched) == 1:
        host_id = matched[0]
        if not new_macs:
            return host_id, [], False
        host = HOSTS["hosts"][host_id]
        host["macs"] = sorted(set(host.get("macs") or []) | set(new_macs))
        host["updated_at"] = time.time()
        for mac in new_macs:
            MAC_INDEX[mac] = host_id
        print(
            f"attached macs={','.join(new_macs)} to host {host_id} from {source}",
            flush=True,
        )
        return host_id, [], True

    previous = len(HOSTS["conflicts"])
    record_conflict_locked(matched, macs, source, boot_id)
    changed = True
    if len(HOSTS["conflicts"]) == previous:
        # Existing conflict updated its counters; persist the update too.
        changed = True
    return None, matched, changed


def resolve_host_locked(target, strict=False):
    if target is None:
        return None
    text = str(target).strip()
    if not text:
        return None
    host = HOSTS["hosts"].get(text)
    if host:
        return host
    lowered = text.lower()
    for candidate in HOSTS["hosts"].values():
        alias = candidate.get("alias")
        if alias and alias.lower() == lowered:
            return candidate
    mac = normalize_mac(text)
    if mac and mac in MAC_INDEX:
        return HOSTS["hosts"].get(MAC_INDEX[mac])
    if len(lowered) >= 4:
        matches = [
            candidate
            for host_id, candidate in HOSTS["hosts"].items()
            if host_id.startswith(lowered)
        ]
        if len(matches) == 1:
            return matches[0]
        if len(matches) > 1 and strict:
            ids = ", ".join(sorted(match["host_id"] for match in matches))
            raise ApiError(409, f"ambiguous host_id prefix {text!r}: {ids}")
    return None


def force_host_key(host_id):
    return f"host:{host_id}"


def force_mac_key(mac):
    return f"mac:{mac}"


def load_force_locked():
    FORCE.clear()
    try:
        with open(FORCE_FILE, encoding="utf-8") as handle:
            data = json.load(handle)
    except (FileNotFoundError, json.JSONDecodeError, OSError):
        return
    if not isinstance(data, dict):
        return
    now = time.time()
    for raw_key, raw_expiry in data.items():
        key = str(raw_key)
        if not key.startswith(("host:", "mac:")):
            mac = normalize_mac(key)
            if not mac:
                continue
            key = force_mac_key(mac)
        try:
            expiry = float(raw_expiry or 0)
        except (TypeError, ValueError):
            expiry = 0.0
        if expiry == 0 or expiry > now:
            FORCE[key] = expiry


def save_force_locked():
    atomic_write_json(FORCE_FILE, FORCE)


def prune_force_locked(now_ts):
    expired = [key for key, expiry in FORCE.items() if expiry and expiry <= now_ts]
    if expired:
        for key in expired:
            FORCE.pop(key, None)
        save_force_locked()


def consume_force_locked(host_id, macs):
    keys = []
    if host_id:
        keys.append(force_host_key(host_id))
    keys.extend(force_mac_key(mac) for mac in macs)
    matched = [key for key in keys if key in FORCE]
    if not matched:
        return False
    for key in matched:
        FORCE.pop(key, None)
    save_force_locked()
    return True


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


def decide(macs, boot_mac=None, boot_if=None, pxe_mac=None, pxe_if=None):
    macs = sorted(set(macs))
    with LOCK:
        now_ts = time.time()
        prune_force_locked(now_ts)
        host_id, conflict_hosts, changed = assign_macs_locked(macs, "decide", None)
        if changed:
            save_hosts_locked()
        alias = None
        if host_id:
            alias = HOSTS["hosts"].get(host_id, {}).get("alias")
        if consume_force_locked(host_id, macs):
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
        f"decide macs={','.join(macs) or '-'} host_id={host_id or '-'} "
        f"alias={alias or '-'} conflict={','.join(conflict_hosts) or '-'} "
        f"boot_mac={boot_mac or '-'} boot_if={boot_if or '-'} "
        f"pxe_mac={pxe_mac or '-'} pxe_if={pxe_if or '-'} "
        f"action={action} reason={reason}",
        flush=True,
    )
    return host_id, alias, action, reason


def boot_script_lines(hostname, boot_mac=None, boot_if=None, pxe_mac=None, pxe_if=None):
    server = CONFIG["serverAddress"]
    port = CONFIG["httpPort"]
    cmdline = CONFIG.get("kernelCmdline", "").strip()
    if hostname:
        cmdline = f"{cmdline} mcAnMuXi.hostname={hostname}".strip()
    for key, value in (
        ("mcAnMuXi.boot_mac", boot_mac),
        ("mcAnMuXi.boot_if", boot_if),
        ("mcAnMuXi.pxe_mac", pxe_mac),
        ("mcAnMuXi.pxe_if", pxe_if),
    ):
        if value:
            cmdline = f"{cmdline} {key}={value}".strip()
    return [
        f"kernel --name kernel http://{server}:{port}/bzImage",
        f"initrd --name initrd0 http://{server}:{port}/initrd",
        f"boot kernel initrd=initrd0 {cmdline}",
    ]


LOCAL_BOOT_LINES = [
    "echo mcAnMuXi: trying local UEFI boot...",
    "sanboot --no-describe --drive 0x80 || exit",
]

# Generated with: nix run nixpkgs#figlet -- -f digital "MCAnMuXi"
MENU_BANNER = [
    "+-+-+-+-+-+-+-+-+",
    "|M|C|A|n|M|u|X|i|",
    "+-+-+-+-+-+-+-+-+",
]


def ipxe_script(hostname, action, boot_mac=None, boot_if=None, pxe_mac=None, pxe_if=None):
    label = hostname or "unassigned"
    boot_lines = boot_script_lines(
        hostname,
        boot_mac=boot_mac,
        boot_if=boot_if,
        pxe_mac=pxe_mac,
        pxe_if=pxe_if,
    )
    if action == "local":
        return "\n".join(
            [
                "#!ipxe",
                *LOCAL_BOOT_LINES,
                "",
            ]
        )
    if action == "netboot":
        return "\n".join(
            [
                "#!ipxe",
                f"echo mcAnMuXi: booting NixOS netboot ({label})...",
                *boot_lines,
                "echo mcAnMuXi: kernel boot failed",
                *LOCAL_BOOT_LINES,
                "",
            ]
        )
    timeout_ms = int(float(CONFIG.get("menuTimeout", 10)) * 1000)
    timeout_seconds = max(1, (timeout_ms + 999) // 1000)
    menu_banner = [f"item --gap {line}" for line in MENU_BANNER]
    return "\n".join(
        [
            "#!ipxe",
            # Basic ANSI pairs work on the EFI text console, which does not
            # decode 24-bit SGR colour sequences.
            "cpair --foreground 7 --background 0 0",
            "cpair --foreground 7 --background 0 1",
            "cpair --foreground 7 --background 4 2",
            "cpair --foreground 6 --background 0 3",
            "cpair --foreground 7 --background 1 5",
            "menu MCAnMuXi netboot",
            *menu_banner,
            "item",
            f"item --gap host: {label}",
            "item",
            "item --key n netboot [n] Boot NixOS netboot (SSH + desktop)",
            "item --key l local [l] Boot local system (UEFI)",
            "item",
            f"item --gap ENTER select | ESC local boot | auto local in {timeout_seconds}s",
            f"choose --default local --timeout {timeout_ms} action && goto ${{action}} || goto local",
            ":netboot",
            f"echo mcAnMuXi: booting NixOS netboot ({label})...",
            *boot_lines,
            "echo mcAnMuXi: kernel boot failed",
            "goto local",
            ":local",
            *LOCAL_BOOT_LINES,
            "",
        ]
    )


def host_public_locked(host):
    return {
        "host_id": host["host_id"],
        "macs": list(host.get("macs") or []),
        "alias": host.get("alias"),
        "created_at": host.get("created_at"),
        "updated_at": host.get("updated_at"),
    }


def hosts_payload():
    with LOCK:
        hosts = [host_public_locked(host) for host in HOSTS["hosts"].values()]
        hosts.sort(
            key=lambda item: (
                (item.get("alias") or "").lower(),
                item["host_id"],
            )
        )
        conflicts = []
        for conflict in HOSTS["conflicts"]:
            item = dict(conflict)
            item["host_ids"] = list(conflict.get("host_ids") or [])
            item["macs"] = list(conflict.get("macs") or [])
            conflicts.append(item)
        return {"hosts": hosts, "conflicts": conflicts}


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
            item["interfaces"] = [dict(iface) for iface in client.get("interfaces") or []]
            item["macs"] = list(client.get("macs") or [])
            item["ips"] = list(client.get("ips") or [])
            host_id = client.get("host_id")
            host = HOSTS["hosts"].get(host_id) if host_id else None
            if host:
                item["alias"] = host.get("alias")
                item["hostname"] = host.get("alias") or client.get("reported_hostname") or ""
            else:
                item["alias"] = None
                item["hostname"] = client.get("reported_hostname") or ""
            item["age"] = round(max(0.0, now_ts - client["last_seen"]), 1)
            clients.append(item)
    clients.sort(
        key=lambda item: (
            (item.get("hostname") or "").lower(),
            item.get("host_id") or "",
            item.get("boot_id") or "",
        )
    )
    return {"clients": clients}


def parse_interfaces_field(form):
    if "interfaces" not in form:
        return None
    raw_values = form.get("interfaces") or [""]
    try:
        parsed = json.loads(raw_values[0] or "[]")
    except json.JSONDecodeError:
        raise ApiError(400, "interfaces must be a JSON array")
    if not isinstance(parsed, list):
        raise ApiError(400, "interfaces must be a JSON array")
    interfaces = []
    for raw in parsed:
        if not isinstance(raw, dict):
            continue
        name = str(raw.get("name") or "").strip()[:64]
        mac = normalize_mac(raw.get("mac") or "")
        if not mac:
            continue
        physical = raw.get("physical") is True
        if isinstance(raw.get("wireless"), bool):
            wireless = raw.get("wireless")
        else:
            wireless = name.startswith(("wl", "wlan", "ath", "ra"))
        interfaces.append(
            {
                "name": name,
                "mac": mac,
                "physical": physical,
                "wireless": wireless,
            }
        )
    return interfaces


def register_client(form):
    interfaces = parse_interfaces_field(form)
    if interfaces is None:
        macs = sorted(set(normalize_macs((form.get("macs") or [""])[0])))
        interfaces = []
    else:
        macs = sorted(
            {
                iface["mac"]
                for iface in interfaces
                if iface["physical"] and not iface["wireless"]
            }
        )
    if not macs:
        raise ApiError(400, "no valid wired physical MAC address")

    reported_hostname = (form.get("hostname") or [""])[0].strip()[:128]
    boot_id = (form.get("boot_id") or [""])[0].strip()[:128]
    if not boot_id:
        boot_id = f"session-{uuid.uuid4().hex}"
    ips = []
    for raw_ip in re.split(r"[,\s]+", (form.get("ips") or [""])[0]):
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

    now_ts = time.time()
    with LOCK:
        host_id, conflict_hosts, changed = assign_macs_locked(
            macs, "register", boot_id
        )
        if changed:
            save_hosts_locked()
        host = HOSTS["hosts"].get(host_id) if host_id else None
        alias = host.get("alias") if host else None
        previous = REGISTRATIONS.get(boot_id)
        REGISTRATIONS[boot_id] = {
            "host_id": host_id,
            "reported_hostname": reported_hostname,
            "boot_id": boot_id,
            "macs": macs,
            "interfaces": interfaces,
            "ips": ips,
            "conflict": host_id is None,
            "conflict_hosts": conflict_hosts,
            "first_seen": previous["first_seen"] if previous else now_ts,
            "last_seen": now_ts,
        }
    print(
        f"register hostname={reported_hostname or '-'} host_id={host_id or '-'} "
        f"alias={alias or '-'} boot_id={boot_id} ips={','.join(ips) or '-'} "
        f"macs={','.join(macs)}"
        + (f" conflict={','.join(conflict_hosts)}" if conflict_hosts else ""),
        flush=True,
    )
    return {
        "ok": True,
        "host_id": host_id,
        "alias": alias,
        "macs": macs,
        "conflict": host_id is None,
    }


def resolve_target_or_error_locked(target):
    host = resolve_host_locked(target, strict=True)
    if not host:
        raise ApiError(404, f"unknown host target {target!r}")
    return host


def set_force_locked(payload):
    try:
        ttl = float(payload.get("ttl", 600))
    except (TypeError, ValueError):
        raise ApiError(400, "ttl must be a number")
    expiry = time.time() + ttl if ttl > 0 else 0.0
    target_macs = []
    host_id = None
    with LOCK:
        if "target" in payload:
            target = payload.get("target")
            host = resolve_host_locked(target, strict=True)
            if host:
                host_id = host["host_id"]
                target_macs = list(host.get("macs") or [])
                keys = [force_host_key(host_id)]
            else:
                mac = normalize_mac(target)
                if not mac:
                    raise ApiError(404, f"unknown host target {target!r}")
                target_macs = [mac]
                keys = [force_mac_key(mac)]
        elif "host_id" in payload:
            host = resolve_host_locked(payload.get("host_id"), strict=True)
            if not host:
                raise ApiError(404, f"unknown host {payload.get('host_id')!r}")
            host_id = host["host_id"]
            target_macs = list(host.get("macs") or [])
            keys = [force_host_key(host_id)]
        else:
            macs = strict_macs(payload.get("macs") or [], "macs")
            if not macs:
                raise ApiError(400, "no valid MAC address")
            target_macs = macs
            keys = [force_mac_key(mac) for mac in macs]
        prune_force_locked(time.time())
        for key in keys:
            FORCE[key] = expiry
        save_force_locked()
    print(
        f"force-next-boot host_id={host_id or '-'} macs={','.join(target_macs)} "
        f"ttl={ttl:g}",
        flush=True,
    )
    return {
        "ok": True,
        "host_id": host_id,
        "macs": target_macs,
        "expiry": expiry,
    }


def set_alias_locked(payload):
    target = payload.get("target") or payload.get("host_id")
    with LOCK:
        host = resolve_target_or_error_locked(target)
        alias = normalize_alias(payload.get("alias"))
        if alias:
            for other in HOSTS["hosts"].values():
                if other["host_id"] == host["host_id"]:
                    continue
                other_alias = other.get("alias")
                if other_alias and other_alias.lower() == alias.lower():
                    raise ApiError(
                        409,
                        f"alias {alias!r} is already used by host {other['host_id']}",
                    )
        host["alias"] = alias
        host["updated_at"] = time.time()
        save_hosts_locked()
        print(
            f"host {host['host_id']} alias set to {alias or '-'}",
            flush=True,
        )
        return host_public_locked(host)


def modify_macs_locked(payload):
    target = payload.get("target") or payload.get("host_id")
    add = strict_macs(payload.get("add") or [], "add")
    remove = strict_macs(payload.get("remove") or [], "remove")
    if set(add) & set(remove):
        raise ApiError(400, "cannot add and remove the same MAC in one request")
    if not add and not remove:
        raise ApiError(400, "specify add and/or remove MACs")
    with LOCK:
        host = resolve_target_or_error_locked(target)
        host_id = host["host_id"]
        current = set(host.get("macs") or [])
        for mac in remove:
            if mac not in current:
                raise ApiError(400, f"MAC {mac} is not assigned to host {host_id}")
        remaining = current - set(remove)
        if remove and not remaining and not add:
            raise ApiError(
                400,
                "cannot remove the last MAC from a host; merge or split the host instead",
            )
        for mac in add:
            owner = MAC_INDEX.get(mac)
            if owner and owner != host_id:
                raise ApiError(
                    409,
                    f"MAC {mac} belongs to host {owner}; merge or move it first",
                )
        updated = sorted(remaining | set(add))
        if not updated:
            raise ApiError(400, "host would have no MAC addresses")
        for mac in remove:
            MAC_INDEX.pop(mac, None)
        for mac in add:
            MAC_INDEX[mac] = host_id
        host["macs"] = updated
        host["updated_at"] = time.time()
        prune_conflicts_locked()
        save_hosts_locked()
        print(
            f"host {host_id} macs updated to {','.join(updated)}",
            flush=True,
        )
        return host_public_locked(host)


def locally_administered_mac(mac):
    return bool(int(mac[:2], 16) & 0x02)


def prune_local_macs_locked(payload):
    target = payload.get("target") or payload.get("host_id")
    dry_run = bool(payload.get("dry_run"))
    with LOCK:
        host = resolve_target_or_error_locked(target)
        local = [
            mac
            for mac in host.get("macs") or []
            if locally_administered_mac(mac)
        ]
        if local and len(local) == len(host.get("macs") or []):
            raise ApiError(
                400,
                "refusing to remove all MACs from a host",
            )
        if local and not dry_run:
            remaining = [
                mac
                for mac in host.get("macs") or []
                if not locally_administered_mac(mac)
            ]
            for mac in local:
                MAC_INDEX.pop(mac, None)
            host["macs"] = remaining
            host["updated_at"] = time.time()
            prune_conflicts_locked()
            save_hosts_locked()
            print(
                f"pruned {len(local)} locally-administered MACs from host "
                f"{host['host_id']}: {','.join(sorted(local))}",
                flush=True,
            )
        return {
            "host": host_public_locked(host),
            "removed": sorted(local),
            "dry_run": dry_run,
        }


def move_mac_locked(payload):
    macs = strict_macs([payload.get("mac")], "mac")
    if not macs:
        raise ApiError(400, "mac is required")
    mac = macs[0]
    target = payload.get("to") or payload.get("target")
    with LOCK:
        source_id = MAC_INDEX.get(mac)
        if not source_id:
            raise ApiError(404, f"MAC {mac} is not assigned to any host")
        source = HOSTS["hosts"].get(source_id)
        destination = resolve_target_or_error_locked(target)
        destination_id = destination["host_id"]
        if source_id == destination_id:
            raise ApiError(400, f"MAC {mac} already belongs to host {destination_id}")
        if source and len(source.get("macs") or []) <= 1:
            raise ApiError(
                400,
                f"cannot move the last MAC from host {source_id}; merge or split the host instead",
            )
        if source:
            source["macs"] = [item for item in source.get("macs") or [] if item != mac]
            source["updated_at"] = time.time()
        destination["macs"] = sorted(set(destination.get("macs") or []) | {mac})
        destination["updated_at"] = time.time()
        MAC_INDEX[mac] = destination_id
        prune_conflicts_locked()
        save_hosts_locked()
        print(
            f"moved MAC {mac} from host {source_id} to host {destination_id}",
            flush=True,
        )
        return {
            "source": host_public_locked(source) if source else None,
            "host": host_public_locked(destination),
            "mac": mac,
        }


def merge_hosts_locked(payload):
    into_target = payload.get("into")
    raw_from = payload.get("from") or []
    if isinstance(raw_from, str):
        raw_from = [raw_from]
    if not isinstance(raw_from, list) or not raw_from:
        raise ApiError(400, "from must be a non-empty list of host targets")
    with LOCK:
        into = resolve_target_or_error_locked(into_target)
        into_id = into["host_id"]
        absorbed = []
        seen = {into_id}
        for raw_target in raw_from:
            host = resolve_target_or_error_locked(raw_target)
            if host["host_id"] in seen:
                raise ApiError(400, f"duplicate host target {raw_target!r}")
            seen.add(host["host_id"])
            absorbed.append(host)
        merged_hosts = [into, *absorbed]
        if "alias" in payload:
            alias = normalize_alias(payload.get("alias"))
            if alias:
                for other in HOSTS["hosts"].values():
                    if other["host_id"] in seen:
                        continue
                    other_alias = other.get("alias")
                    if other_alias and other_alias.lower() == alias.lower():
                        raise ApiError(
                            409,
                            f"alias {alias!r} is already used by host {other['host_id']}",
                        )
        else:
            aliases = [host.get("alias") for host in merged_hosts if host.get("alias")]
            unique = {alias.lower() for alias in aliases}
            if len(unique) > 1:
                raise ApiError(
                    409,
                    "hosts have different aliases; pass alias explicitly (or clear it)",
                )
            alias = aliases[0] if aliases else None

        combined_macs = sorted(
            {mac for host in merged_hosts for mac in host.get("macs") or []}
        )
        into["macs"] = combined_macs
        into["alias"] = alias
        into["updated_at"] = time.time()
        into["created_at"] = min(
            float(host.get("created_at") or time.time()) for host in merged_hosts
        )
        force_changed = False
        into_key = force_host_key(into_id)
        for host in absorbed:
            host_id = host["host_id"]
            for mac in host.get("macs") or []:
                MAC_INDEX[mac] = into_id
            HOSTS["hosts"].pop(host_id, None)
            old_key = force_host_key(host_id)
            if old_key in FORCE:
                old_expiry = FORCE.pop(old_key)
                if old_expiry == 0 or old_expiry > time.time():
                    existing = FORCE.get(into_key)
                    if existing is None or existing == 0 or (
                        old_expiry != 0 and old_expiry > existing
                    ):
                        FORCE[into_key] = old_expiry
                force_changed = True
        prune_conflicts_locked()
        save_hosts_locked()
        if force_changed:
            save_force_locked()
        print(
            f"merged hosts {','.join(host['host_id'] for host in absorbed)} "
            f"into {into_id} alias={alias or '-'}",
            flush=True,
        )
        return host_public_locked(into)


def split_host_locked(payload):
    target = payload.get("target") or payload.get("host_id")
    macs = strict_macs(payload.get("macs") or [], "macs")
    if not macs:
        raise ApiError(400, "specify at least one MAC to split into a new host")
    with LOCK:
        host = resolve_target_or_error_locked(target)
        current = set(host.get("macs") or [])
        missing = [mac for mac in macs if mac not in current]
        if missing:
            raise ApiError(
                400,
                f"MACs not assigned to host {host['host_id']}: {', '.join(missing)}",
            )
        remaining = sorted(current - set(macs))
        if not remaining:
            raise ApiError(
                400,
                "cannot split all MACs; the original host would have no MAC addresses",
            )
        alias = normalize_alias(payload.get("alias")) if "alias" in payload else None
        if alias:
            for other in HOSTS["hosts"].values():
                other_alias = other.get("alias")
                if other_alias and other_alias.lower() == alias.lower():
                    raise ApiError(
                        409,
                        f"alias {alias!r} is already used by host {other['host_id']}",
                    )
        now = time.time()
        new_id = uuid.uuid4().hex
        new_host = {
            "host_id": new_id,
            "macs": sorted(macs),
            "alias": alias,
            "created_at": now,
            "updated_at": now,
        }
        host["macs"] = remaining
        host["updated_at"] = now
        HOSTS["hosts"][new_id] = new_host
        for mac in macs:
            MAC_INDEX[mac] = new_id
        prune_conflicts_locked()
        save_hosts_locked()
        print(
            f"split macs={','.join(sorted(macs))} from host {host['host_id']} "
            f"into new host {new_id} alias={alias or '-'}",
            flush=True,
        )
        return {
            "source": host_public_locked(host),
            "host": host_public_locked(new_host),
        }


def dismiss_conflict_locked(payload):
    conflict_id = str(payload.get("id") or "").strip()
    if not conflict_id:
        raise ApiError(400, "conflict id is required")
    with LOCK:
        for index, conflict in enumerate(HOSTS["conflicts"]):
            if conflict["id"] == conflict_id:
                HOSTS["conflicts"].pop(index)
                save_hosts_locked()
                print(f"dismissed conflict {conflict_id}", flush=True)
                return {"ok": True, "id": conflict_id}
    raise ApiError(404, f"unknown conflict {conflict_id!r}")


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

    def read_json(self):
        body = self.read_body()
        if body is None:
            raise ApiError(400, "invalid body")
        try:
            payload = json.loads(body.decode("utf-8") or "{}")
        except (UnicodeDecodeError, json.JSONDecodeError):
            raise ApiError(400, "invalid JSON")
        if not isinstance(payload, dict):
            raise ApiError(400, "JSON body must be an object")
        return payload

    def require_local(self):
        if not self.is_local():
            raise ApiError(403, "local access only")

    def do_GET(self):
        try:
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
                boot_mac = normalize_mac((params.get("boot_mac") or [""])[0])
                pxe_mac = normalize_mac((params.get("pxe_mac") or [""])[0])
                boot_if = (params.get("boot_if") or [""])[0].strip()
                pxe_if = (params.get("pxe_if") or [""])[0].strip()
                if not re.match(r"^net[0-9]+$", boot_if):
                    boot_if = None
                if not re.match(r"^net[0-9]+$", pxe_if):
                    pxe_if = None
                _host_id, alias, action, _reason = decide(
                    sorted(set(macs)),
                    boot_mac=boot_mac,
                    boot_if=boot_if,
                    pxe_mac=pxe_mac,
                    pxe_if=pxe_if,
                )
                self.send_body(
                    200,
                    ipxe_script(
                        alias,
                        action,
                        boot_mac=boot_mac,
                        boot_if=boot_if,
                        pxe_mac=pxe_mac,
                        pxe_if=pxe_if,
                    ),
                )
                return
            if parsed.path == "/v1/clients":
                self.require_local()
                self.send_json(200, clients_payload())
                return
            if parsed.path == "/v1/hosts":
                self.require_local()
                self.send_json(200, hosts_payload())
                return
            self.send_json(404, {"error": "not found"})
        except ApiError as exc:
            self.send_json(exc.status, {"error": exc.message})
        except Exception as exc:  # pragma: no cover - keep the daemon alive
            print(f"error handling GET {self.path}: {exc!r}", flush=True)
            self.send_json(500, {"error": "internal server error"})

    def do_POST(self):
        try:
            parsed = urlparse(self.path)
            if parsed.path == "/v1/register":
                body = self.read_body()
                if body is None:
                    raise ApiError(400, "invalid body")
                try:
                    form = parse_qs(
                        body.decode("utf-8"), keep_blank_values=True
                    )
                except UnicodeDecodeError:
                    raise ApiError(400, "invalid encoding")
                result = register_client(form)
                self.send_json(200, result)
                return

            if parsed.path in {
                "/v1/force",
                "/v1/hosts/alias",
                "/v1/hosts/macs",
                "/v1/hosts/move-mac",
                "/v1/hosts/prune-local-macs",
                "/v1/hosts/merge",
                "/v1/hosts/split",
                "/v1/hosts/conflicts/dismiss",
            }:
                self.require_local()
                payload = self.read_json()
                if parsed.path == "/v1/force":
                    result = set_force_locked(payload)
                elif parsed.path == "/v1/hosts/alias":
                    result = set_alias_locked(payload)
                elif parsed.path == "/v1/hosts/macs":
                    result = modify_macs_locked(payload)
                elif parsed.path == "/v1/hosts/move-mac":
                    result = move_mac_locked(payload)
                elif parsed.path == "/v1/hosts/prune-local-macs":
                    result = prune_local_macs_locked(payload)
                elif parsed.path == "/v1/hosts/merge":
                    result = merge_hosts_locked(payload)
                elif parsed.path == "/v1/hosts/split":
                    result = split_host_locked(payload)
                else:
                    result = dismiss_conflict_locked(payload)
                self.send_json(200, result)
                return

            self.send_json(404, {"error": "not found"})
        except ApiError as exc:
            self.send_json(exc.status, {"error": exc.message})
        except Exception as exc:  # pragma: no cover - keep the daemon alive
            print(f"error handling POST {self.path}: {exc!r}", flush=True)
            self.send_json(500, {"error": "internal server error"})


def main():
    global CONFIG, STATE_DIR, HOSTS_FILE, FORCE_FILE
    parser = argparse.ArgumentParser(description="mcAnMuXi netboot boot control server")
    parser.add_argument("--config", default="/etc/mcAnMuXi-netboot/config.json")
    parser.add_argument(
        "--state-dir", default="/var/lib/mcAnMuXi-netboot/state"
    )
    args = parser.parse_args()

    with open(args.config, encoding="utf-8") as handle:
        CONFIG = json.load(handle)
    STATE_DIR = args.state_dir
    HOSTS_FILE = os.path.join(STATE_DIR, "hosts.json")
    FORCE_FILE = os.path.join(STATE_DIR, "force.json")
    os.makedirs(STATE_DIR, mode=0o700, exist_ok=True)
    with LOCK:
        load_hosts_locked()
        seed_hosts_if_needed_locked()
        load_force_locked()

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
