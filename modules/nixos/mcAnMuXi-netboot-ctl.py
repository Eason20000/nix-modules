import argparse
import ipaddress
import json
import os
import socket
import sys
import time
import urllib.error
import urllib.request

CONFIG_PATH = os.environ.get(
    "MCANMUXI_NETBOOT_CONFIG", "/etc/mcAnMuXi-netboot/config.json"
)


def load_config():
    with open(CONFIG_PATH, encoding="utf-8") as handle:
        return json.load(handle)


def normalize_mac(value):
    value = value.strip().lower().replace("-", ":")
    parts = value.split(":")
    if len(parts) == 6 and all(len(part) == 2 for part in parts):
        try:
            int("".join(parts), 16)
        except ValueError:
            return None
        return value
    return None


def resolve_target(cfg, target):
    machines = cfg.get("machines", {})
    if target in machines:
        macs = machines[target]
        return target, sorted({m for m in (normalize_mac(x) for x in macs) if m})
    for name, macs in machines.items():
        if name.lower() == target.lower():
            return name, sorted({m for m in (normalize_mac(x) for x in macs) if m})
    mac = normalize_mac(target)
    if mac:
        return mac, [mac]
    known = ", ".join(sorted(machines)) or "(none configured)"
    raise SystemExit(f"unknown machine {target!r}; known machines: {known}")


def api_url(cfg, path):
    return f"http://127.0.0.1:{int(cfg['controlPort'])}{path}"


def api_get(cfg, path):
    with urllib.request.urlopen(api_url(cfg, path), timeout=5) as response:
        return json.load(response)


def api_post(cfg, path, payload):
    request = urllib.request.Request(
        api_url(cfg, path),
        data=json.dumps(payload).encode("utf-8"),
        headers={"Content-Type": "application/json"},
        method="POST",
    )
    with urllib.request.urlopen(request, timeout=5) as response:
        return json.load(response)


def cmd_clients(args, cfg):
    clients = api_get(cfg, "/v1/clients").get("clients", [])
    if args.json:
        print(json.dumps(clients, indent=2, sort_keys=True))
        return
    if not clients:
        print("No registered netboot clients.")
        return
    print(f"{'HOSTNAME':<26} {'IPS':<28} {'AGE':>5}  MACS")
    for client in clients:
        ips = ",".join(client.get("ips") or []) or "-"
        macs = ",".join(client.get("macs") or []) or "-"
        age = f"{int(client.get('age', 0))}s"
        print(f"{client.get('hostname', '-'):<26} {ips:<28} {age:>5}  {macs}")


def cmd_force_next_boot(args, cfg):
    name, macs = resolve_target(cfg, args.target)
    if not macs:
        raise SystemExit(f"machine {name} has no valid MAC address")
    api_post(cfg, "/v1/force", {"macs": macs, "ttl": args.ttl})
    expiry = "until consumed" if args.ttl <= 0 else f"for {args.ttl:g}s"
    print(f"Forced next boot to netboot for {name} ({', '.join(macs)}) {expiry}.")


def choose_ip(cfg, ips):
    if not ips:
        return None
    prefix = int(cfg.get("prefixLength", 24))
    try:
        network = ipaddress.IPv4Network(
            f"{cfg['serverAddress']}/{prefix}", strict=False
        )
    except ValueError:
        network = None
    if network is not None:
        for ip in ips:
            try:
                if ipaddress.IPv4Address(ip) in network:
                    return ip
            except ValueError:
                continue
    return ips[0]


def send_magic_packets(macs, broadcast):
    sock = socket.socket(socket.AF_INET, socket.SOCK_DGRAM)
    try:
        sock.setsockopt(socket.SOL_SOCKET, socket.SO_BROADCAST, 1)
        for mac in macs:
            packet = b"\xff" * 6 + bytes.fromhex(mac.replace(":", "")) * 16
            for _ in range(3):
                sock.sendto(packet, (broadcast, 9))
                time.sleep(0.05)
    finally:
        sock.close()


def wait_for_registration(cfg, macs, started, timeout):
    wanted = set(macs)
    deadline = time.time() + timeout
    while time.time() < deadline:
        try:
            clients = api_get(cfg, "/v1/clients").get("clients", [])
        except (OSError, urllib.error.URLError):
            clients = []
        for client in clients:
            if not (wanted & set(client.get("macs") or [])):
                continue
            if float(client.get("last_seen", 0)) < started - 1.0:
                continue
            ip = choose_ip(cfg, client.get("ips") or [])
            if ip:
                return client, ip
        time.sleep(2)
    return None, None


def wait_for_ssh(ip, timeout):
    deadline = time.time() + timeout
    while time.time() < deadline:
        try:
            with socket.create_connection((ip, 22), timeout=2):
                return True
        except OSError:
            time.sleep(1)
    return False


def cmd_wake(args, cfg):
    name, macs = resolve_target(cfg, args.target)
    if not macs:
        raise SystemExit(f"machine {name} has no valid MAC address")
    prefix = int(cfg.get("prefixLength", 24))
    broadcast = cfg.get("broadcastAddress")
    if not broadcast:
        broadcast = str(
            ipaddress.IPv4Network(
                f"{cfg['serverAddress']}/{prefix}", strict=False
            ).broadcast_address
        )
    api_post(cfg, "/v1/force", {"macs": macs, "ttl": args.ttl})
    started = time.time()
    send_magic_packets(macs, broadcast)
    print(
        f"Sent Wake-on-LAN packet to {name} ({', '.join(macs)}) via {broadcast}; "
        "waiting for netboot registration..."
    )
    client, ip = wait_for_registration(cfg, macs, started, args.timeout)
    if not client:
        raise SystemExit(
            f"timed out after {args.timeout:g}s waiting for {name} to register"
        )
    print(
        f"{client.get('hostname', name)} registered: "
        f"ip={ip} macs={','.join(client.get('macs') or [])}"
    )
    if not wait_for_ssh(ip, args.ssh_timeout):
        print(
            f"warning: port 22 on {ip} is not reachable yet after {args.ssh_timeout:g}s",
            file=sys.stderr,
        )
    print(f"ssh nixos@{ip}")
    if args.ssh:
        os.execvp("ssh", ["ssh", f"nixos@{ip}"])


def main():
    parser = argparse.ArgumentParser(prog="mcAnMuXi-netboot")
    parser.add_argument("command", choices=["clients", "wake", "force-next-boot"])
    parser.add_argument("rest", nargs=argparse.REMAINDER)
    args, _ = parser.parse_known_args()
    cfg = load_config()

    if args.command == "clients":
        sub = argparse.ArgumentParser(prog="mcAnMuXi-clients")
        sub.add_argument("--json", action="store_true")
        cmd_clients(sub.parse_args(args.rest), cfg)
        return

    if args.command == "force-next-boot":
        sub = argparse.ArgumentParser(prog="mcAnMuXi-force-next-boot")
        sub.add_argument("target")
        sub.add_argument("--ttl", type=float, default=0)
        cmd_force_next_boot(sub.parse_args(args.rest), cfg)
        return

    if args.command == "wake":
        sub = argparse.ArgumentParser(prog="mcAnMuXi-wake")
        sub.add_argument("target")
        sub.add_argument("--ttl", type=float, default=600)
        sub.add_argument("--timeout", type=float, default=180)
        sub.add_argument("--ssh-timeout", type=float, default=60)
        sub.add_argument("--ssh", action="store_true")
        cmd_wake(sub.parse_args(args.rest), cfg)
        return


if __name__ == "__main__":
    main()
