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
    "-o",
    "ConnectTimeout=10",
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
    if len(lowered) >= 4:
        matches = [
            host for host in hosts if host.get("host_id", "").startswith(lowered)
        ]
        if len(matches) == 1:
            return matches[0]
        if len(matches) > 1:
            ids = ", ".join(sorted(host["host_id"] for host in matches))
            raise SystemExit(f"ambiguous host_id prefix {text!r}: {ids}")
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
    names = (
        ", ".join(
            sorted(host.get("alias") or host["host_id"] for host in hosts)
        )
        or "(none)"
    )
    raise SystemExit(f"unknown host {target!r}; known hosts: {names}")


def target_label(info):
    return info.get("alias") or info.get("host_id") or ",".join(info["macs"])


def format_timestamp(value):
    try:
        return time.strftime("%Y-%m-%d %H:%M:%S", time.localtime(float(value)))
    except (TypeError, ValueError, OSError):
        return "-"


def interface_suffix(iface):
    if iface.get("wireless"):
        return "(wifi)"
    if not iface.get("physical"):
        return "(virt)"
    return ""


def interface_text(interfaces):
    return ",".join(
        f"{iface.get('name') or '?'}={iface.get('mac')}{interface_suffix(iface)}"
        for iface in interfaces
    )


def print_clients_table(clients):
    if not clients:
        print("No registered netboot clients.")
        return
    print(f"{'HOSTNAME':<24} {'HOST_ID':<12} {'IPS':<24} {'AGE':>5}  INTERFACES")
    for client in clients:
        ips = ",".join(client.get("ips") or []) or "-"
        age = f"{int(client.get('age', 0))}s"
        interfaces = client.get("interfaces") or []
        if interfaces:
            iface_text = interface_text(interfaces)
        else:
            iface_text = ",".join(client.get("macs") or []) or "-"
        host_id = client.get("host_id")
        host_label = host_id[:12] if host_id else "!conflict"
        print(
            f"{client.get('hostname') or '-':<24} {host_label:<12} "
            f"{ips:<24} {age:>5}  {iface_text}"
        )


def print_hosts_table(hosts):
    if not hosts:
        print("No hosts in the persistent host database.")
        return
    print(f"{'HOST_ID':<34} {'ALIAS':<24} MACS")
    for host in hosts:
        print(
            f"{host['host_id']:<34} {host.get('alias') or '-':<24} "
            f"{','.join(host.get('macs') or []) or '-'}"
        )


def print_conflicts_table(conflicts, hosts):
    if not conflicts:
        return
    hosts_by_id = {host["host_id"]: host for host in hosts}
    print("Conflicts (not merged automatically):")
    print(f"{'CONFLICT_ID':<14} {'HOSTS':<38} MACS")
    for conflict in conflicts:
        labels = []
        for host_id in conflict.get("host_ids") or []:
            host = hosts_by_id.get(host_id)
            alias = host.get("alias") if host else None
            labels.append(f"{alias}({host_id[:8]})" if alias else host_id[:12])
        print(
            f"{conflict.get('id', '-'):<14} {','.join(labels):<38} "
            f"{','.join(conflict.get('macs') or []) or '-'}"
        )


def cmd_status(args, cfg):
    hosts_payload = api_get(cfg, "/v1/hosts")
    clients = api_get(cfg, "/v1/clients").get("clients", [])
    hosts = hosts_payload.get("hosts", [])
    conflicts = hosts_payload.get("conflicts", [])
    if args.json:
        print(
            json.dumps(
                {
                    "clients": clients,
                    "hosts": hosts,
                    "conflicts": conflicts,
                },
                indent=2,
                sort_keys=True,
            )
        )
        return
    print(
        f"Online clients: {len(clients)} | Hosts: {len(hosts)} | "
        f"Conflicts: {len(conflicts)}"
    )
    if clients:
        print()
        print_clients_table(clients)
    if conflicts:
        print()
        print_conflicts_table(conflicts, hosts)


def cmd_clients(args, cfg):
    while True:
        clients = api_get(cfg, "/v1/clients").get("clients", [])
        if args.json:
            print(json.dumps(clients, indent=2, sort_keys=True), flush=True)
        else:
            if args.watch and sys.stdout.isatty():
                print("\033[2J\033[H", end="")
            print_clients_table(clients)
            sys.stdout.flush()
        if not args.watch:
            return
        try:
            time.sleep(args.interval)
        except KeyboardInterrupt:
            return


def cmd_force_next_boot(args, cfg):
    info = resolve_target(cfg, args.target, allow_unknown_mac=True)
    if not info["macs"]:
        raise SystemExit(f"target {args.target!r} has no valid MAC address")
    api_post(cfg, "/v1/force", {"target": args.target, "ttl": args.ttl})
    expiry = "until consumed" if args.ttl <= 0 else f"for {args.ttl:g}s"
    print(
        f"Forced next boot to netboot for {target_label(info)} "
        f"({', '.join(info['macs'])}) {expiry}.",
        flush=True,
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


def wait_for_registration(cfg, host_id, macs, started, timeout, label):
    wanted = set(macs)
    deadline = time.time() + timeout
    last_report = started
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
        if time.time() - last_report >= 10:
            elapsed = int(time.time() - started)
            print(
                f"waiting for {label} to register... ({elapsed}s)",
                flush=True,
            )
            last_report = time.time()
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
    label = target_label(info)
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
        f"Sent Wake-on-LAN packet to {label} "
        f"({', '.join(info['macs'])}) via {broadcast}; "
        "waiting for netboot registration...",
        flush=True,
    )
    client, ip = wait_for_registration(
        cfg, info["host_id"], info["macs"], started, args.timeout, label
    )
    if not client:
        raise SystemExit(
            f"timed out after {args.timeout:g}s waiting for {label} to register"
        )
    print(
        f"{client.get('hostname') or label} registered: "
        f"ip={ip} host_id={client.get('host_id') or '-'} "
        f"macs={','.join(client.get('macs') or [])}",
        flush=True,
    )
    if not wait_for_ssh(ip, args.ssh_timeout):
        print(
            f"warning: port 22 on {ip} is not reachable yet after {args.ssh_timeout:g}s",
            file=sys.stderr,
            flush=True,
        )
        if args.ssh:
            raise SystemExit(1)
    print(f"ssh nixos@{ip}", flush=True)
    if args.ssh:
        sys.stdout.flush()
        sys.stderr.flush()
        os.execvp("ssh", ["ssh", *SSH_OPTIONS, f"nixos@{ip}"])


def find_online_client(cfg, target):
    hosts = api_get(cfg, "/v1/hosts").get("hosts", [])
    host = resolve_host(hosts, target)
    mac = normalize_mac(target)
    if not host and not mac:
        names = (
            ", ".join(
                sorted(
                    item.get("alias") or item["host_id"] for item in hosts
                )
            )
            or "(none)"
        )
        raise SystemExit(f"unknown host {target!r}; known hosts: {names}")
    clients = api_get(cfg, "/v1/clients").get("clients", [])
    matches = []
    for client in clients:
        if host and client.get("host_id") == host["host_id"]:
            matches.append(client)
        elif mac and mac in (client.get("macs") or []):
            matches.append(client)
    if not matches:
        raise SystemExit(f"{target!r} is not currently online")
    client = max(matches, key=lambda item: float(item.get("last_seen", 0)))
    ip = choose_ip(cfg, client.get("ips") or [])
    if not ip:
        raise SystemExit(f"{target!r} has no global IPv4 address")
    return client, ip


def cmd_ssh(args, cfg):
    _client, ip = find_online_client(cfg, args.target)
    remote = list(args.remote or [])
    if remote and remote[0] == "--":
        remote = remote[1:]
    sys.stdout.flush()
    sys.stderr.flush()
    os.execvp(
        "ssh", ["ssh", *SSH_OPTIONS, f"nixos@{ip}", *remote]
    )


def cmd_hosts(args, cfg):
    if args.hosts_command == "list":
        payload = api_get(cfg, "/v1/hosts")
        if args.json:
            print(json.dumps(payload, indent=2, sort_keys=True))
            return
        print_hosts_table(payload.get("hosts", []))
        conflicts = payload.get("conflicts", [])
        if conflicts:
            print()
            print_conflicts_table(conflicts, payload.get("hosts", []))
        return
    if args.hosts_command == "show":
        payload = api_get(cfg, "/v1/hosts")
        hosts = payload.get("hosts", [])
        host = resolve_host(hosts, args.target)
        if not host:
            raise SystemExit(f"unknown host {args.target!r}")
        clients = [
            client
            for client in api_get(cfg, "/v1/clients").get("clients", [])
            if client.get("host_id") == host["host_id"]
        ]
        print(f"Host ID: {host['host_id']}")
        print(f"Alias:   {host.get('alias') or '-'}")
        print(f"MACs:    {', '.join(host.get('macs') or []) or '-'}")
        print(f"Created: {format_timestamp(host.get('created_at'))}")
        print(f"Updated: {format_timestamp(host.get('updated_at'))}")
        conflict_items = [
            conflict
            for conflict in payload.get("conflicts", [])
            if host["host_id"] in (conflict.get("host_ids") or [])
        ]
        if conflict_items:
            print(f"Conflicts: {', '.join(c.get('id', '-') for c in conflict_items)}")
        if not clients:
            print("Online:  no")
            return
        print(f"Online:  {len(clients)}")
        for client in clients:
            ips = ",".join(client.get("ips") or []) or "-"
            interfaces = client.get("interfaces") or []
            iface_text = interface_text(interfaces) or "-"
            print(
                f"  boot_id={client.get('boot_id', '-')} "
                f"ips={ips} age={int(client.get('age', 0))}s "
                f"interfaces={iface_text}"
            )
        return
    if args.hosts_command == "alias":
        host = api_post(
            cfg,
            "/v1/hosts/alias",
            {"target": args.target, "alias": args.alias},
        )
        print(
            f"Host {host['host_id']} alias set to {host.get('alias') or '-'} "
            "(takes effect on next PXE boot)."
        )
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
    if args.hosts_command == "move-mac":
        result = api_post(
            cfg,
            "/v1/hosts/move-mac",
            {"mac": args.mac, "to": args.target},
        )
        source = result.get("source") or {}
        host = result["host"]
        print(
            f"Moved {result['mac']} from {source.get('host_id', '-')} "
            f"to {host['host_id']} alias={host.get('alias') or '-'}."
        )
        return
    if args.hosts_command == "prune-local-macs":
        result = api_post(
            cfg,
            "/v1/hosts/prune-local-macs",
            {"target": args.target, "dry_run": args.dry_run},
        )
        removed = result.get("removed") or []
        prefix = "Would remove" if args.dry_run else "Removed"
        if not removed:
            print(f"No locally-administered MACs on {result['host']['host_id']}.")
        else:
            print(
                f"{prefix} {len(removed)} locally-administered MACs from "
                f"{result['host']['host_id']}: {', '.join(removed)}."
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


def cmd_complete(args, cfg):
    payload = api_get(cfg, "/v1/hosts")
    hosts = payload.get("hosts", [])
    values = []
    if args.kind in ("targets", "hosts"):
        for host in hosts:
            if host.get("alias"):
                values.append(host["alias"])
            values.append(host["host_id"])
    if args.kind in ("targets", "macs"):
        for host in hosts:
            values.extend(host.get("macs") or [])
    if args.kind == "conflicts":
        values = [
            conflict.get("id", "")
            for conflict in payload.get("conflicts", [])
        ]
    for value in sorted(set(item for item in values if item)):
        print(value)


BASH_COMPLETION = r'''_amxcli_complete() {
  local cur prev cmd sub sub_idx i argnum targets macs conflicts
  COMPREPLY=()
  cur="${COMP_WORDS[COMP_CWORD]}"
  prev="${COMP_WORDS[COMP_CWORD-1]}"
  cmd=""
  for ((i=1; i<COMP_CWORD; i++)); do
    case "${COMP_WORDS[i]}" in
      status|clients|hosts|force|force-next-boot|wake|ssh|completion) cmd="${COMP_WORDS[i]}"; break ;;
    esac
  done
  if [[ -z "$cmd" ]]; then
    COMPREPLY=( $(compgen -W "status clients hosts force wake ssh completion" -- "$cur") )
    return
  fi
  case "$cmd" in
    clients)
      COMPREPLY=( $(compgen -W "--json --watch --interval" -- "$cur") )
      return ;;
    completion)
      COMPREPLY=( $(compgen -W "bash zsh fish" -- "$cur") )
      return ;;
    wake)
      if [[ "$prev" == "--ttl" || "$prev" == "--timeout" || "$prev" == "--ssh-timeout" ]]; then return; fi
      if [[ "$cur" == -* ]]; then
        COMPREPLY=( $(compgen -W "--ssh --ttl --timeout --ssh-timeout" -- "$cur") )
      else
        COMPREPLY=( $(compgen -W "$(amxcli complete targets 2>/dev/null)" -- "$cur") )
      fi
      return ;;
    force|force-next-boot)
      if [[ "$prev" == "--ttl" ]]; then return; fi
      if [[ "$cur" == -* ]]; then
        COMPREPLY=( $(compgen -W "--ttl" -- "$cur") )
      else
        COMPREPLY=( $(compgen -W "$(amxcli complete targets 2>/dev/null)" -- "$cur") )
      fi
      return ;;
    ssh)
      COMPREPLY=( $(compgen -W "$(amxcli complete targets 2>/dev/null)" -- "$cur") )
      return ;;
    hosts)
      sub=""
      sub_idx=0
      for ((i=2; i<COMP_CWORD; i++)); do
        if [[ -z "$sub" ]]; then
          case "${COMP_WORDS[i]}" in
            list|show|alias|clear-alias|add-mac|remove-mac|move-mac|prune-local-macs|merge|split|dismiss-conflict)
              sub="${COMP_WORDS[i]}"; sub_idx=$i ;;
          esac
        fi
      done
      if [[ -z "$sub" ]]; then
        COMPREPLY=( $(compgen -W "list show alias clear-alias add-mac remove-mac move-mac prune-local-macs merge split dismiss-conflict" -- "$cur") )
        return
      fi
      argnum=0
      for ((i=sub_idx+1; i<COMP_CWORD; i++)); do
        case "${COMP_WORDS[i]}" in --*) ;; *) argnum=$((argnum+1)) ;; esac
      done
      targets="$(amxcli complete targets 2>/dev/null)"
      macs="$(amxcli complete macs 2>/dev/null)"
      conflicts="$(amxcli complete conflicts 2>/dev/null)"
      case "$sub" in
        list)
          COMPREPLY=( $(compgen -W "--json" -- "$cur") ) ;;
        show|clear-alias|merge|prune-local-macs)
          COMPREPLY=( $(compgen -W "$targets" -- "$cur") ) ;;
        alias)
          if (( argnum == 0 )); then COMPREPLY=( $(compgen -W "$targets" -- "$cur") ); fi ;;
        add-mac|remove-mac|split)
          if (( argnum == 0 )); then
            COMPREPLY=( $(compgen -W "$targets" -- "$cur") )
          else
            COMPREPLY=( $(compgen -W "$macs" -- "$cur") )
          fi ;;
        move-mac)
          if (( argnum == 0 )); then
            COMPREPLY=( $(compgen -W "$macs" -- "$cur") )
          else
            COMPREPLY=( $(compgen -W "$targets" -- "$cur") )
          fi ;;
        dismiss-conflict)
          COMPREPLY=( $(compgen -W "$conflicts" -- "$cur") ) ;;
      esac
      return ;;
  esac
}
complete -F _amxcli_complete amxcli
'''

ZSH_COMPLETION = r'''#compdef amxcli

_amxcli_targets() {
  local -a targets
  targets=(${(f)"$(amxcli complete targets 2>/dev/null)"})
  _describe 'target' targets
}

_amxcli_macs() {
  local -a macs
  macs=(${(f)"$(amxcli complete macs 2>/dev/null)"})
  _describe 'mac' macs
}

_amxcli_conflicts() {
  local -a conflicts
  conflicts=(${(f)"$(amxcli complete conflicts 2>/dev/null)"})
  _describe 'conflict' conflicts
}

_amxcli() {
  local -a commands
  commands=(
    'status:show online clients and host summary'
    'clients:list online netboot clients'
    'hosts:manage persistent hosts'
    'force:force next boot to netboot'
    'wake:wake a host and wait for registration'
    'ssh:open SSH to an online netboot client'
    'completion:print shell completion script'
  )
  if (( CURRENT == 2 )); then
    _describe 'command' commands
    return
  fi
  case $words[2] in
    hosts)
      if (( CURRENT == 3 )); then
        _values 'hosts command' list show alias clear-alias add-mac remove-mac move-mac prune-local-macs merge split dismiss-conflict
        return
      fi
      case $words[3] in
        list) _arguments '--json' ;;
        show|clear-alias|prune-local-macs) _amxcli_targets ;;
        alias)
          if (( CURRENT == 4 )); then _amxcli_targets; fi ;;
        add-mac|remove-mac|split)
          if (( CURRENT == 4 )); then _amxcli_targets; else _amxcli_macs; fi ;;
        move-mac)
          if (( CURRENT == 4 )); then _amxcli_macs; else _amxcli_targets; fi ;;
        merge) _arguments '--alias[alias]:alias:' '*:target:_amxcli_targets' ;;
        dismiss-conflict) _amxcli_conflicts ;;
      esac ;;
    clients) _arguments '--json' '--watch' '--interval[seconds]:seconds:' ;;
    status) _arguments '--json' ;;
    wake) _arguments '--ssh' '--ttl[seconds]:seconds:' '--timeout[seconds]:seconds:' '--ssh-timeout[seconds]:seconds:' '1:target:_amxcli_targets' ;;
    force|force-next-boot) _arguments '--ttl[seconds]:seconds:' '1:target:_amxcli_targets' ;;
    ssh) _arguments '1:target:_amxcli_targets' '*:command:' ;;
    completion) _values 'shell' bash zsh fish ;;
  esac
}

_amxcli "$@"
'''

FISH_COMPLETION = r'''function __amxcli_targets
    amxcli complete targets 2>/dev/null
end

function __amxcli_macs
    amxcli complete macs 2>/dev/null
end

function __amxcli_conflicts
    amxcli complete conflicts 2>/dev/null
end

complete -c amxcli -f

complete -c amxcli -n "__fish_use_subcommand" -a status -d "Show online clients and host summary"
complete -c amxcli -n "__fish_use_subcommand" -a clients -d "List online netboot clients"
complete -c amxcli -n "__fish_use_subcommand" -a hosts -d "Manage persistent hosts"
complete -c amxcli -n "__fish_use_subcommand" -a force -d "Force next boot to netboot"
complete -c amxcli -n "__fish_use_subcommand" -a wake -d "Wake a host and wait for registration"
complete -c amxcli -n "__fish_use_subcommand" -a ssh -d "Open SSH to an online netboot client"
complete -c amxcli -n "__fish_use_subcommand" -a completion -d "Print shell completion script"

complete -c amxcli -n "__fish_seen_subcommand_from status" -l json
complete -c amxcli -n "__fish_seen_subcommand_from clients" -l json
complete -c amxcli -n "__fish_seen_subcommand_from clients" -l watch
complete -c amxcli -n "__fish_seen_subcommand_from clients" -l interval -r

complete -c amxcli -n "__fish_seen_subcommand_from hosts; and not __fish_seen_subcommand_from list show alias clear-alias add-mac remove-mac move-mac prune-local-macs merge split dismiss-conflict" -a "list show alias clear-alias add-mac remove-mac move-mac prune-local-macs merge split dismiss-conflict"
complete -c amxcli -n "__fish_seen_subcommand_from hosts; and __fish_seen_subcommand_from list" -l json
complete -c amxcli -n "__fish_seen_subcommand_from hosts; and __fish_seen_subcommand_from show clear-alias prune-local-macs merge" -a "(__amxcli_targets)"
complete -c amxcli -n "__fish_seen_subcommand_from hosts; and __fish_seen_subcommand_from alias add-mac remove-mac move-mac split" -a "(__amxcli_targets) (__amxcli_macs)"
complete -c amxcli -n "__fish_seen_subcommand_from hosts; and __fish_seen_subcommand_from merge split" -l alias -r
complete -c amxcli -n "__fish_seen_subcommand_from hosts; and __fish_seen_subcommand_from dismiss-conflict" -a "(__amxcli_conflicts)"

complete -c amxcli -n "__fish_seen_subcommand_from force; or __fish_seen_subcommand_from force-next-boot" -l ttl -r
complete -c amxcli -n "__fish_seen_subcommand_from force; or __fish_seen_subcommand_from force-next-boot" -a "(__amxcli_targets)"
complete -c amxcli -n "__fish_seen_subcommand_from wake" -l ssh
complete -c amxcli -n "__fish_seen_subcommand_from wake" -l ttl -r
complete -c amxcli -n "__fish_seen_subcommand_from wake" -l timeout -r
complete -c amxcli -n "__fish_seen_subcommand_from wake" -l ssh-timeout -r
complete -c amxcli -n "__fish_seen_subcommand_from wake" -a "(__amxcli_targets)"
complete -c amxcli -n "__fish_seen_subcommand_from ssh" -a "(__amxcli_targets)"
complete -c amxcli -n "__fish_seen_subcommand_from completion" -a "bash zsh fish"
'''


def cmd_completion(args, _cfg):
    if args.shell == "bash":
        sys.stdout.write(BASH_COMPLETION)
    elif args.shell == "zsh":
        sys.stdout.write(ZSH_COMPLETION)
    else:
        sys.stdout.write(FISH_COMPLETION)


def add_hosts_subcommands(parser):
    sub = parser.add_subparsers(dest="hosts_command", required=True)

    list_parser = sub.add_parser("list", help="list hosts and conflicts")
    list_parser.add_argument("--json", action="store_true")

    show_parser = sub.add_parser("show", help="show one host and online state")
    show_parser.add_argument("target")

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

    move_parser = sub.add_parser(
        "move-mac", help="atomically move a MAC to another host"
    )
    move_parser.add_argument("mac")
    move_parser.add_argument("target")

    prune_parser = sub.add_parser(
        "prune-local-macs",
        help="remove locally-administered (random) MACs from a host",
    )
    prune_parser.add_argument("target")
    prune_parser.add_argument("--dry-run", action="store_true")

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


def build_parser():
    parser = argparse.ArgumentParser(
        prog="amxcli", description="Manage mcAnMuXi netboot clients and hosts"
    )
    sub = parser.add_subparsers(
        dest="command",
        required=True,
        metavar="{status,clients,hosts,force,wake,ssh,completion}",
    )

    status = sub.add_parser("status", help="show online clients and host summary")
    status.add_argument("--json", action="store_true")

    clients = sub.add_parser("clients", help="list online netboot clients")
    clients.add_argument("--json", action="store_true")
    clients.add_argument("--watch", action="store_true")
    clients.add_argument("--interval", type=float, default=2.0)

    hosts = sub.add_parser("hosts", help="manage persistent hosts")
    add_hosts_subcommands(hosts)

    force = sub.add_parser(
        "force",
        aliases=["force-next-boot"],
        help="force next boot to netboot",
    )
    force.add_argument("target")
    force.add_argument("--ttl", type=float, default=0)

    wake = sub.add_parser("wake", help="wake a host and wait for registration")
    wake.add_argument("target")
    wake.add_argument("--ttl", type=float, default=600)
    wake.add_argument("--timeout", type=float, default=180)
    wake.add_argument("--ssh-timeout", type=float, default=60)
    wake.add_argument("--ssh", action="store_true")

    ssh = sub.add_parser("ssh", help="open SSH to an online netboot client")
    ssh.add_argument("target")
    ssh.add_argument("remote", nargs=argparse.REMAINDER)

    completion = sub.add_parser(
        "completion", help="print shell completion script"
    )
    completion.add_argument("shell", choices=["bash", "zsh", "fish"])

    complete = sub.add_parser("complete")
    complete.add_argument("kind", choices=["targets", "hosts", "macs", "conflicts"])
    sub._choices_actions = [
        action for action in sub._choices_actions if action.dest != "complete"
    ]

    return parser


def main():
    parser = build_parser()
    if len(sys.argv) == 1:
        parser.print_help()
        return
    args = parser.parse_args()
    if args.command == "completion":
        cmd_completion(args, None)
        return
    cfg = load_config()
    if args.command == "status":
        cmd_status(args, cfg)
    elif args.command == "clients":
        cmd_clients(args, cfg)
    elif args.command == "hosts":
        cmd_hosts(args, cfg)
    elif args.command in ("force", "force-next-boot"):
        cmd_force_next_boot(args, cfg)
    elif args.command == "wake":
        cmd_wake(args, cfg)
    elif args.command == "ssh":
        cmd_ssh(args, cfg)
    elif args.command == "complete":
        cmd_complete(args, cfg)


if __name__ == "__main__":
    main()
