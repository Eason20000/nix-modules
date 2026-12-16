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
SSH_OPTIONS = [
    "-o",
    "StrictHostKeyChecking=no",
    "-o",
    "UserKnownHostsFile=/dev/null",
    "-o",
    "LogLevel=ERROR",
]


def load_config():
    with open(CONFIG_PATH, encoding="utf-8") as handle:
        return json.load(handle)


def normalize_mac(value):
    value = str(value).strip().lower().replace("-", ":")
    parts = value.split(":")
    if len(parts) == 6 and all(len(part) == 2 for part in parts):
        try:
            int("".join(parts), 16)
        except ValueError:
            return None
        if value == "00:00:00:00:00:00":
            return None
        return value
    return None


def api_url(cfg, path):
    return f"http://127.0.0.1:{int(cfg['controlPort'])}{path}"


def api_request(cfg, path, payload=None):
    method = "GET" if payload is None else "POST"
    data = None
    headers = {}
    if payload is not None:
        data = json.dumps(payload).encode("utf-8")
        headers["Content-Type"] = "application/json"
    request = urllib.request.Request(
        api_url(cfg, path), data=data, headers=headers, method=method
    )
    try:
        with urllib.request.urlopen(request, timeout=5) as response:
            return json.load(response)
    except urllib.error.HTTPError as exc:
        try:
            body = json.loads(exc.read().decode("utf-8"))
            message = body.get("error") or body
        except Exception:
            message = str(exc)
        raise SystemExit(f"control API error ({exc.code}): {message}")
    except urllib.error.URLError as exc:
        raise SystemExit(f"cannot reach mcAnMuXi control API: {exc.reason}")


def api_get(cfg, path):
    return api_request(cfg, path)


def api_post(cfg, path, payload):
    return api_request(cfg, path, payload)


def resolve_host(hosts, target):
    text = str(target).strip()
    for host in hosts:
        if host.get("host_id") == text:
            return host
    lowered = text.lower()
    for host in hosts:
        alias = host.get("alias")
        if alias and alias.lower() == lowered:
            return host
    mac = normalize_mac(text)
    if mac:
        for host in hosts:
            if mac in (host.get("macs") or []):
                return host
    return None


def resolve_target(cfg, target, allow_unknown_mac=False):
    payload = api_get(cfg, "/v1/hosts")
    hosts = payload.get("hosts", [])
    host = resolve_host(hosts, target)
    if host:
        return {
            "host_id": host["host_id"],
            "alias": host.get("alias"),
            "macs": list(host.get("macs") or []),
            "host": host,
        }
    mac = normalize_mac(target)
    if mac:
        if allow_unknown_mac:
            return {
                "host_id": None,
                "alias": None,
                "macs": [mac],
                "host": None,
            }
        raise SystemExit(f"unknown MAC {target!r} (not in host database)")
    names = ", ".join(
        sorted(
            host.get("alias") or host["host_id"]
            for host in hosts
        )
    ) or "(none)"
    raise SystemExit(f"unknown host {target!r}; known hosts: {names}")


def target_label(info):
    return info.get("alias") or info.get("host_id") or ",".join(info["macs"])


def cmd_clients(args, cfg):
    clients = api_get(cfg, "/v1/clients").get("clients", [])
    if args.json:
        print(json.dumps(clients, indent=2, sort_keys=True))
        return
    if not clients:
        print("No registered netboot clients.")
        return
    print(f"{'HOSTNAME':<24} {'HOST_ID':<12} {'IPS':<24} {'AGE':>5}  INTERFACES")
    for client in clients:
        ips = ",".join(client.get("ips") or []) or "-"
        age = f"{int(client.get('age', 0))}s"
        interfaces = client.get("interfaces") or []
        if interfaces:
            iface_text = ",".join(
                f"{iface.get('name') or '?'}={iface.get('mac')}"
                + ("" if iface.get("physical") else "(virt)")
                for iface in interfaces
            )
        else:
            iface_text = ",".join(client.get("macs") or []) or "-"
        host_id = client.get("host_id")
        if host_id:
            host_label = host_id[:12]
        else:
            host_label = "!conflict"
        print(
            f"{client.get('hostname') or '-':<24} {host_label:<12} "
            f"{ips:<24} {age:>5}  {iface_text}"
        )


def cmd_force_next_boot(args, cfg):
    info = resolve_target(cfg, args.target, allow_unknown_mac=True)
    if not info["macs"]:
        raise SystemExit(f"target {args.target!r} has no valid MAC address")
    api_post(cfg, "/v1/force", {"target": args.target, "ttl": args.ttl})
    expiry = "until consumed" if args.ttl <= 0 else f"for {args.ttl:g}s"
    print(
        f"Forced next boot to netboot for {target_label(info)} "
        f"({', '.join(info['macs'])}) {expiry}."
    )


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


def wait_for_registration(cfg, host_id, macs, started, timeout):
    wanted = set(macs)
    deadline = time.time() + timeout
    while time.time() < deadline:
        try:
            clients = api_get(cfg, "/v1/clients").get("clients", [])
        except (OSError, urllib.error.URLError):
            clients = []
        for client in clients:
            matches_host = bool(host_id) and client.get("host_id") == host_id
            if not matches_host and not (wanted & set(client.get("macs") or [])):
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
    info = resolve_target(cfg, args.target, allow_unknown_mac=True)
    if not info["macs"]:
        raise SystemExit(f"target {args.target!r} has no valid MAC address")
    prefix = int(cfg.get("prefixLength", 24))
    broadcast = cfg.get("broadcastAddress")
    if not broadcast:
        broadcast = str(
            ipaddress.IPv4Network(
                f"{cfg['serverAddress']}/{prefix}", strict=False
            ).broadcast_address
        )
    api_post(cfg, "/v1/force", {"target": args.target, "ttl": args.ttl})
    started = time.time()
    send_magic_packets(info["macs"], broadcast)
    print(
        f"Sent Wake-on-LAN packet to {target_label(info)} "
        f"({', '.join(info['macs'])}) via {broadcast}; "
        "waiting for netboot registration..."
    )
    client, ip = wait_for_registration(
        cfg, info["host_id"], info["macs"], started, args.timeout
    )
    if not client:
        raise SystemExit(
            f"timed out after {args.timeout:g}s waiting for "
            f"{target_label(info)} to register"
        )
    print(
        f"{client.get('hostname') or target_label(info)} registered: "
        f"ip={ip} host_id={client.get('host_id') or '-'} "
        f"macs={','.join(client.get('macs') or [])}"
    )
    if not wait_for_ssh(ip, args.ssh_timeout):
        print(
            f"warning: port 22 on {ip} is not reachable yet after {args.ssh_timeout:g}s",
            file=sys.stderr,
        )
    print(f"ssh nixos@{ip}")
    if args.ssh:
        os.execvp("ssh", ["ssh", *SSH_OPTIONS, f"nixos@{ip}"])


def print_hosts_payload(payload, as_json):
    if as_json:
        print(json.dumps(payload, indent=2, sort_keys=True))
        return
    hosts = payload.get("hosts", [])
    if not hosts:
        print("No hosts in the persistent host database.")
    else:
        print(f"{'HOST_ID':<34} {'ALIAS':<24} MACS")
        for host in hosts:
            print(
                f"{host['host_id']:<34} {host.get('alias') or '-':<24} "
                f"{','.join(host.get('macs') or []) or '-'}"
            )
    conflicts = payload.get("conflicts", [])
    if conflicts:
        print("\nConflicts (not merged automatically):")
        print(f"{'CONFLICT_ID':<14} {'HOSTS':<38} MACS")
        for conflict in conflicts:
            host_ids = ",".join(
                host_id[:12] for host_id in conflict.get("host_ids") or []
            )
            print(
                f"{conflict.get('id', '-'):<14} {host_ids:<38} "
                f"{','.join(conflict.get('macs') or []) or '-'}"
            )


def cmd_hosts(args, cfg):
    if args.hosts_command == "list":
        print_hosts_payload(api_get(cfg, "/v1/hosts"), args.json)
        return
    if args.hosts_command == "alias":
        host = api_post(
            cfg,
            "/v1/hosts/alias",
            {"target": args.target, "alias": args.alias},
        )
        print(f"Host {host['host_id']} alias set to {host.get('alias') or '-'}.")
        return
    if args.hosts_command == "clear-alias":
        host = api_post(
            cfg,
            "/v1/hosts/alias",
            {"target": args.target, "alias": None},
        )
        print(f"Host {host['host_id']} alias cleared.")
        return
    if args.hosts_command == "add-mac":
        host = api_post(
            cfg,
            "/v1/hosts/macs",
            {"target": args.target, "add": [args.mac]},
        )
        print(
            f"Host {host['host_id']} MACs: {', '.join(host.get('macs') or [])}."
        )
        return
    if args.hosts_command == "remove-mac":
        host = api_post(
            cfg,
            "/v1/hosts/macs",
            {"target": args.target, "remove": [args.mac]},
        )
        print(
            f"Host {host['host_id']} MACs: {', '.join(host.get('macs') or [])}."
        )
        return
    if args.hosts_command == "merge":
        payload = {"into": args.into, "from": args.from_hosts}
        if args.alias is not None:
            payload["alias"] = args.alias
        host = api_post(cfg, "/v1/hosts/merge", payload)
        print(
            f"Merged into host {host['host_id']} alias={host.get('alias') or '-'} "
            f"MACs: {', '.join(host.get('macs') or [])}."
        )
        return
    if args.hosts_command == "split":
        payload = {"target": args.target, "macs": args.macs}
        if args.alias is not None:
            payload["alias"] = args.alias
        result = api_post(cfg, "/v1/hosts/split", payload)
        source = result["source"]
        host = result["host"]
        print(
            f"Split new host {host['host_id']} alias={host.get('alias') or '-'} "
            f"MACs: {', '.join(host.get('macs') or [])}; "
            f"source {source['host_id']} keeps: {', '.join(source.get('macs') or [])}."
        )
        return
    if args.hosts_command == "dismiss-conflict":
        api_post(cfg, "/v1/hosts/conflicts/dismiss", {"id": args.id})
        print(f"Dismissed conflict {args.id}.")
        return


def build_hosts_parser():
    parser = argparse.ArgumentParser(prog="mcAnMuXi-hosts")
    sub = parser.add_subparsers(dest="hosts_command", required=True)

    list_parser = sub.add_parser("list", help="list hosts and conflicts")
    list_parser.add_argument("--json", action="store_true")

    alias_parser = sub.add_parser("alias", help="set a host alias")
    alias_parser.add_argument("target")
    alias_parser.add_argument("alias")

    clear_parser = sub.add_parser("clear-alias", help="clear a host alias")
    clear_parser.add_argument("target")

    add_parser = sub.add_parser("add-mac", help="attach a MAC to a host")
    add_parser.add_argument("target")
    add_parser.add_argument("mac")

    remove_parser = sub.add_parser("remove-mac", help="detach a MAC from a host")
    remove_parser.add_argument("target")
    remove_parser.add_argument("mac")

    merge_parser = sub.add_parser("merge", help="merge hosts into one host")
    merge_parser.add_argument("into")
    merge_parser.add_argument("from_hosts", nargs="+", metavar="from")
    merge_parser.add_argument("--alias")

    split_parser = sub.add_parser("split", help="split MACs into a new host")
    split_parser.add_argument("target")
    split_parser.add_argument("macs", nargs="+", metavar="mac")
    split_parser.add_argument("--alias")

    dismiss_parser = sub.add_parser(
        "dismiss-conflict", help="remove a recorded conflict"
    )
    dismiss_parser.add_argument("id")
    return parser


def main():
    parser = argparse.ArgumentParser(prog="mcAnMuXi-netboot")
    parser.add_argument(
        "command",
        choices=["clients", "wake", "force-next-boot", "hosts"],
    )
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

    if args.command == "hosts":
        cmd_hosts(build_hosts_parser().parse_args(args.rest), cfg)
        return


if __name__ == "__main__":
    main()
