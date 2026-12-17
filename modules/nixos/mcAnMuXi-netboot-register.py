import glob
import json
import os
import re
import socket
import subprocess
import sys
import time
import urllib.parse
import urllib.request

SERVER = "@SERVER@"
IP_BIN = "@IP@"
MAC_RE = re.compile(r"^[0-9a-f]{2}(?::[0-9a-f]{2}){5}$")
ALIAS_RE = re.compile(r"^[A-Za-z0-9](?:[A-Za-z0-9-]{0,61}[A-Za-z0-9])?$")
REPORT_INTERVAL = 15


def cmdline_hostname():
    try:
        with open("/proc/cmdline", encoding="utf-8") as handle:
            for item in handle.read().split():
                if item.startswith("mcAnMuXi.hostname="):
                    name = item.split("=", 1)[1].strip()
                    if ALIAS_RE.match(name):
                        return name
    except OSError:
        pass
    return None


def apply_hostname():
    target = cmdline_hostname()
    if not target:
        return
    if socket.gethostname() == target:
        return
    try:
        socket.sethostname(target)
        print(f"set hostname to {target}", flush=True)
    except OSError as exc:
        print(f"warning: cannot set hostname to {target}: {exc}", file=sys.stderr, flush=True)


def collect_interfaces():
    interfaces = []
    for path in sorted(glob.glob("/sys/class/net/*")):
        name = os.path.basename(path)
        if name == "lo":
            continue
        try:
            with open(os.path.join(path, "address"), encoding="utf-8") as handle:
                mac = handle.read().strip().lower()
        except OSError:
            continue
        if not MAC_RE.match(mac) or mac == "00:00:00:00:00:00":
            continue
        interfaces.append(
            {
                "name": name,
                "mac": mac,
                "physical": os.path.exists(os.path.join(path, "device")),
                "wireless": os.path.exists(os.path.join(path, "wireless")),
            }
        )
    return interfaces


def collect_ips():
    try:
        result = subprocess.run(
            [IP_BIN, "-4", "-o", "addr", "show", "scope", "global"],
            check=False,
            capture_output=True,
            text=True,
            timeout=5,
        )
    except (OSError, subprocess.SubprocessError):
        return []
    ips = []
    for line in result.stdout.splitlines():
        fields = line.split()
        if "inet" not in fields:
            continue
        index = fields.index("inet")
        if index + 1 >= len(fields):
            continue
        ip = fields[index + 1].split("/", 1)[0]
        if ip.startswith("127.") or ip in ips:
            continue
        ips.append(ip)
    return ips


def boot_id():
    try:
        with open("/proc/sys/kernel/random/boot_id", encoding="utf-8") as handle:
            value = handle.read().strip()
            if value:
                return value
    except OSError:
        pass
    return f"unknown-{int(time.time())}"


def post_registration():
    interfaces = collect_interfaces()
    physical_macs = sorted(
        {
            iface["mac"]
            for iface in interfaces
            if iface["physical"] and not iface["wireless"]
        }
    )
    form = {
        "hostname": socket.gethostname(),
        "boot_id": boot_id(),
        "macs": ",".join(physical_macs),
        "interfaces": json.dumps(interfaces, separators=(",", ":")),
        "ips": ",".join(collect_ips()),
    }
    request = urllib.request.Request(
        f"{SERVER}/v1/register",
        data=urllib.parse.urlencode(form).encode("utf-8"),
        headers={"Content-Type": "application/x-www-form-urlencoded"},
        method="POST",
    )
    with urllib.request.urlopen(request, timeout=8) as response:
        response.read()


def main():
    # The display manager needs the alias before it creates its Xauthority
    # entry, so a dedicated oneshot runs this mode before display-manager.
    if "--hostname-only" in sys.argv:
        apply_hostname()
        return

    while True:
        apply_hostname()
        try:
            post_registration()
        except Exception as exc:
            print(f"registration failed: {exc}", file=sys.stderr, flush=True)
        time.sleep(REPORT_INTERVAL)


if __name__ == "__main__":
    main()
