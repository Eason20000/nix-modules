# nix-modules

Reusable NixOS, nix-darwin, and home-manager modules under the `my.*`
namespace, plus a small package overlay and the `my.lib` helpers.

This repository intentionally contains **no secrets and no SOPS wiring**. Host
definitions, users, and secret files belong in the consuming configuration.

## Outputs

| Output | Description |
|--------|-------------|
| `nixosModules.default` | NixOS modules, package overlay, and `my.lib` |
| `darwinModules.default` | nix-darwin modules, package overlay, and `my.lib` |
| `homeModules.default` | home-manager modules and `my.lib` |
| `homeManagerModules.default` | Alias for `homeModules.default` |
| `lib.my` | `my.lib` helpers (`isNixOS`, `isDarwin`, `queryHosts`, ...) |
| `formatter` | `nixfmt-tree` with `strict = true`, `width = 80` |

## Required inputs

The modules reference dependencies through the consumer's flake `inputs`, so a
consuming flake must provide:

- `nixpkgs`
- `home-manager`
- `impermanence`
- `lanzaboote`
- `nix-flatpak`
- `gamemaker-flake`
- `erosanix`
- `prelude`
- `nix-homebrew`
- `homebrew-core`
- `homebrew-cask`

## Usage

```nix
{
  inputs.nix-modules.url = "github:Eason20000/nix-modules";
  inputs.nix-modules.inputs.nixpkgs.follows = "nixpkgs";
  inputs.nix-modules.inputs.home-manager.follows = "home-manager";
  inputs.nix-modules.inputs.impermanence.follows = "impermanence";
  inputs.nix-modules.inputs.lanzaboote.follows = "lanzaboote";
  inputs.nix-modules.inputs.nix-flatpak.follows = "nix-flatpak";
  inputs.nix-modules.inputs.gamemaker-flake.follows = "gamemaker-flake";
  inputs.nix-modules.inputs.erosanix.follows = "erosanix";
  inputs.nix-modules.inputs.prelude.follows = "prelude";
  inputs.nix-modules.inputs.nix-homebrew.follows = "nix-homebrew";
  inputs.nix-modules.inputs.homebrew-core.follows = "homebrew-core";
  inputs.nix-modules.inputs.homebrew-cask.follows = "homebrew-cask";

  outputs = { self, nixpkgs, nix-modules, ... }@inputs: {
    nixosConfigurations.example = nixpkgs.lib.nixosSystem {
      specialArgs = { inherit inputs; };
      modules = [
        nix-modules.nixosModules.default
        ./hosts/example
      ];
    };
  };
}
```

The consuming host must set the required `my.nixos.base` options and connect any
secret files itself. For example, `my.nixos.buildMachine.sshKeyFile` is a path
supplied by the consumer.

Both base modules import `common/nix-substituters.nix`, the single source for
the generic system-level substituter defaults (`cache.nixos.org` +
`nix-community.cachix.org`). Consumers add private caches at system level via
`nix.settings.extra-substituters` / `extra-trusted-public-keys`; a flake's
`nixConfig` alone does not reach `nixos-rebuild`/`darwin-rebuild` runs that do
not accept the flake config.

## Web proxy and dynamic MagicDNS records

`my.nixos.webProxy` runs an Nginx HTTPS entry point on one host: it issues a
shared ACME wildcard certificate for `*.<domain>` (DNS-01) and publishes
each declared service as `https://<name>.<domain>/`, proxied to the service's
loopback backend. Backends should bind loopback only; the proxy itself is
reached through the tailnet (the `tailscale0` trusted interface).

Service names must also resolve. `my.nixos.headscale.dynamicRecords` lists
`{ name; hostName; }` pairs; on the Headscale host a small generator resolves
each target host's *current* tailnet IPs at runtime and atomically writes
`extra_records_path` JSON (merged with the static `extraRecords`). No
tailnet address is ever written into the Nix configuration. The generator
runs before `headscale.service` (static records only until the node's own
address exists), after `tailscaled`, and on a five-minute timer.

## Forgejo-ready loopback services

Services such as Forgejo (`services.forgejo` with `HTTP_ADDR = "127.0.0.1"`)
can be published through `webProxy` without exposing their backend ports:
set their public domain/`ROOT_URL` to the `https://<name>.<domain>/` name
and declare the loopback port under `my.nixos.webProxy.services`.

## Cluster binary cache (Attic)

`my.nixos.attic` is a server role, declared on one NixOS host, that runs
[`atticd`](https://github.com/zhaofengli/attic) as the cluster binary cache
(SQLite + local storage under `/var/lib/atticd`, persisted through
`my.nixos.impermanence`). The consumer supplies `environmentFile` with the
Attic JWT signing key, and sets `publicKey` after the one-time
`attic cache create` bootstrap. The module uses a static `atticd` user, sets
a 0700 state directory, and never opens a LAN/WAN firewall port; the tailnet
module's trusted `tailscale0` interface is the access boundary.

Clients on NixOS and Darwin discover enabled Attic hosts through
`my.nixos.atticClient` / `my.darwin.atticClient` (`my.lib.queryAtticServers`),
which default to enabled and prepend the cache URL to `nix.settings.substituters`
while adding its public key to `extra-trusted-public-keys`. Caches with an
empty `publicKey` are ignored until bootstrap finishes.

`my.nixos.comin` is a thin wrapper over upstream comin (`services.comin`):
the consumer declares the Forgejo remote URL, branch and a read-only
`accessTokenPath` (for example a SOPS secret); comin polls the remote and
deploys `nixosConfigurations.<hostname>` with the configured operation
(`switch` by default, finite `buildAttemptsLimit`). An optional
`postDeploymentCommand` is passed through (for example to push the new
closure to Attic once per deployment instead of running watch-store).

`my.nixos.attic.settings` passes through to `services.atticd.settings`
(top-level tables replace defaults, `garbage-collection` merges), which is
how an S3 storage backend is configured; credentials come from
`AWS_ACCESS_KEY_ID` / `AWS_SECRET_ACCESS_KEY` in the environment file, and
`memoryMax` bounds the server process by default (4G).

`my.nixos.atticClient.watchStore` adds a systemd service and
`my.darwin.atticClient.watchStore` adds a launchd daemon that run
`attic watch-store <cache> --ignore-upstream-cache-filter` as root and push
every new `/nix/store` path (local builds and substituted paths) to the
discovered cache. They need a `pushTokenFile` supplied by the consumer. Attic
is not a pull-through proxy: the first fetch of a path still uses the upstream
cache, and later hosts use Attic after watch-store uploads it.

## Build machines

Builders declare themselves on their own host configurations; there is no
central host list and no hardcoded tailnet domain.

- A NixOS builder sets `my.nixos.buildMachine.builder.enable = true` with its
  `hostName`, `publicHostKey`, `authorizedKeys`, `systems`, `maxJobs`,
  `speedFactor`, `supportedFeatures`, `mandatoryFeatures`, `protocol`, and
  `sshUser`. It creates the `nix-builder` system user and adds it to
  `nix.settings.trusted-users`.
- A nix-darwin host uses `my.darwin.buildMachine.builder` (native Darwin
  builds, creates `nix-builder` with an explicit `uid`, `/bin/zsh` shell,
  authorized keys, and registers it in `users.knownUsers` so nix-darwin's
  activation actually creates the account; the consumer must also allow the
  account through macOS' SSH Service ACL, e.g. set
  `services.openssh.allowUsers = [ "<primary-user>" "nix-builder" ]`, otherwise
  sshd fails PAM account checks) and/or
  `my.darwin.buildMachine.linuxBuilder` (advertises a Linux builder backend
  such as `input-output-hk/nix-linux-builder`'s `external-builders` or a
  dedicated builder VM; the consumer configures the backend separately).
  `linuxBuilder` only declares endpoint/system/feature metadata for clients;
  its `hostName`, `port`, `sshUser`, and `publicHostKey` default to the
  `builder` values but can point at a separate endpoint such as a VM SSH
  service.
- Client discovery is enabled by default; set
  `my.nixos.buildMachine.enable = false` or
  `my.darwin.buildMachine.enable = false` to opt out, and supply `sshKeyFile`
  when remote machines are discovered. `my.lib.queryBuildMachines`
  collects the normalized exports from both `nixosConfigurations` and
  `darwinConfigurations`, excluding the querying hostname; the module writes
  `nix.buildMachines`, enables `nix.distributedBuilds` when any machine is
  found, and sets `builders-use-substitutes = true`.
- A host with `builder.enable` excludes discovered remote builders whose
  `systems` contain its own host platform, so its own-system builds run
  locally instead of being sent to a remote peer. Builders for other systems
  stay configured (for example an x86 builder still sends aarch64 builds to
  MM24), and non-builder clients keep every discovered builder. This is
  deliberate: Nix always prefers remote builders over local builds and has no
  local speed-factor setting; adding a localhost/local entry as a remote
  builder deadlocks on the output lock (NixOS/nix#2029). Consequently a
  builder host's own-system builds do not overflow to another same-system
  peer; give builder hosts an explicit integer `nix.settings.max-jobs` (and
  align their advertised `maxJobs` if desired) so local concurrency is clear.
- On Darwin the same filtering applies to the native `builder.enable` role.
  `linuxBuilder` is advertised metadata for a consumer-configured Linux
  backend; its local Nix entry (such as nix-darwin's `linux-builder`) remains
  the consumer's responsibility.
- `supportedFeatures` is client-side scheduling metadata and must match what
  the builder can actually do: R9P21-class Linux hosts can advertise
  `benchmark big-parallel kvm nixos-test`; Darwin hosts advertise
  `apple-virt benchmark big-parallel nixos-test`; an external Linux backend
  advertises only the features it really supports (for example
  `benchmark big-parallel`).

## Homebrew

`homebrew.onActivation.cleanup` is `"zap"`: packages not declared in the
generated Brewfile are removed on activation.

## Secrets

This repository does not depend on `sops-nix`, does not contain `.sops.yaml`,
and does not reference a `secrets/` directory. Modules accept paths or values
through options; encrypted-file handling belongs to the consumer.

`modules/nixos/rdu.nix` configures the initrd network and sshd; the consumer
supplies `hostKeys` through `my.nixos.rdu.hostKeys`.

## Network

The network modules keep deployment policy out of the public repository: the
consumer supplies the control-server URL, auth key, ACME provider, and the
generated policy file.

- `my.nixos.net` configures a static IPv4 address through NetworkManager. The
  module is enabled by setting `address`; `interface` and `gateway` are then
  required. `dns` defaults to the gateway. NetworkManager owns the link, so the
  module disables auto-default on the interface and writes a `static-ipv4`
  profile. `routeMetric` and `mtu` optionally pin `ipv4.route-metric` and the
  interface MTU (access points sometimes hand out a bogus DHCP MTU). Setting
  `wireless.ssid` turns the profile into an `802-11-wireless` WPA-PSK
  connection; the PSK is referenced as `$<pskEnv>` (default `WIFI_PSK`) and must
  be supplied through `networking.networkmanager.ensureProfiles.environmentFiles`
  so it never enters the store.
- `my.nixos.rdu` unlocks a disk remotely from the initrd. It brings the link up
  with systemd-networkd (DHCP when `address` is unset, otherwise the static
  address) and starts initrd sshd on the fixed port `2222`. Its `interface`,
  `address`, `gateway`, and `dns` options default to `my.nixos.net` but can be
  set independently, so stage 2 can move the static address to another NIC
  (e.g. wireless) while initrd RDU stays on the wired NIC. The primary user's
  keys are wrapped with `command="systemctl default"` so a session only
  continues the boot.
- `my.nixos.tailnet` runs the Tailscale client against a self-hosted control
  server (`loginServer`) and registers with an `authKeyFile`. Nodes register
  untagged and are owned by the preauth key's user. The module accepts subnet
  routes, trusts `tailscale0` in the host firewall, and passes `--reset` so
  stale prefs cannot block registration. `--accept-routes` is part of the `up`
  flags as well as the set flags, because `up --reset` clears `RouteAll` and a
  re-registration would otherwise drop accepted routes until the set-flags unit
  runs again. It persists `/var/lib/tailscale`, so an impermanent host keeps its
  node identity (and Headscale node) across reboots. It does not enable
  Tailscale SSH.
  Routing features, firewall opening, and advertised routes are internal
  plumbing set by `my.nixos.lanGateway`.
- `my.darwin.tailnet` is the nix-darwin counterpart: `services.tailscale`
  starts the daemon, and a `launchd` oneshot waits for the auth key file and a
  responsive daemon, then retries `tailscale up --reset --login-server ...
  --accept-routes --auth-key=file:<path>` until it succeeds. This ordering
  matters because sops-install-secrets is itself a RunAtLoad daemon.
  Registration state under `/var/lib/tailscale` survives reboots, and MagicDNS
  is left to tailscaled, which installs the resolver through `scutil` and
  `/etc/resolver`.
- `my.nixos.headscale` runs Headscale on 8443 with an embedded DERP region,
  MagicDNS, optional extra records, and an optional policy file. It issues and
  renews its own DNS-01 certificate through `security.acme` using
  `acme.dnsProvider` and `acme.environmentFile`; the consumer must set
  `security.acme.acceptTerms`. Certificate paths, group, reload, DERP, and the
  firewall allow-list are internal. It never fetches the upstream DERP map:
  `derp.urls` is always empty.
- `my.nixos.lanGateway` turns a tailnet node into a subnet router. The consumer
  generates individual `/32` routes and the policy `autoApprovers` grants them.
  The module enables forwarding and the WireGuard port. Prefer `/32` entries
  over a whole LAN.
- `my.lib.mkHeadscalePolicy` builds a policy document from structured inputs.
  `grants` is always emitted (an empty list means deny all; an omitted
  `grants`/`acls` section means allow all). `my.lib.lanAddress` extracts a
  host's LAN address from `my.nixos.net.address` and returns null when it is
  unset.

The graphical public firewall surface is limited to sshd and mDNS. GNOME Remote
Login is reachable only through trusted interfaces such as the tailnet. Keep it
that way when adding desktop services.

## Minecraft club netboot

`my.nixos.mcAnMuXi-netboot.server.enable` runs a ProxyDHCP PXE server for the
club machines. It keeps pixiecore for the low-level ProxyDHCP/TFTP behavior and
only swaps the 64-bit UEFI iPXE binary for a locally built iPXE with an embedded
script (`--ipxe-efi64`) using the upstream `ipxe-legacy.efi` build; it does not
use dnsmasq. `ipxe-legacy.efi` excludes iPXE's USB network stack so iPXE does
not take over USB host controllers, keeping firmware-provided USB keyboards
working in the menu and after `sanboot` on affected AMI/Dell firmware. The
embedded script retries DHCP, collects every `netN/mac`, records the interface
that DHCP configured (`boot_mac`, `boot_if`), and records a best-effort
firmware-PXE interface from cached DHCP (`pxe_mac`, `pxe_if`), then chains
`--replace` to the control server. The control server logs these and appends
`mcAnMuXi.boot_mac=`, `mcAnMuXi.boot_if=`, and (when detected)
`mcAnMuXi.pxe_mac=`/`mcAnMuXi.pxe_if=` to the netboot kernel command line.
`boot_if`/`pxe_if` are iPXE `netN` names, not Linux interface names; use the
MAC to map to `/sys/class/net` in the OS. Every local-boot path (local action, menu timeout/selection, netboot failure,
and DHCP/control-server failure) tries `sanboot --no-describe --drive 0x80`
first and falls back to `exit` only if `sanboot` fails.

- `serverAddress` defaults to the address part of `my.nixos.net.address`;
  `prefixLength` (24) derives the Wake-on-LAN broadcast address unless
  `broadcastAddress` is set. `httpPort` (8080) serves `bzImage`, `initrd`,
  `nix-store.squashfs`, and its torrent through darkhttpd; `controlPort` (8081)
  serves the decision/registration/management API.
- Pixiecore still handles ProxyDHCP on 67, TFTP on 69, and HTTP on 80. No DHCP
  bind is made (`dhcpNoBind`); clients must share the L2 segment and the campus
  DHCP must not publish PXE options or do DHCP snooping.
- Hosts are stored in a persistent runtime-editable database at
  `/var/lib/mcAnMuXi-netboot/state` (declared through
  `my.nixos.impermanence.extraDirectories`, service user
  `mcAnMuXi-netboot`). Each host has a stable generated `host_id`, a unique
  list of physical MACs, and an optional unique hostname-safe `alias`. Unknown
  machines are created automatically from PXE or OS registration; a single
  matching `host_id` absorbs newly seen physical MACs. If one report matches
  multiple existing hosts, the server records a conflict and does not
  auto-merge them.
- `alias` is used as the client hostname: only when it is set does the
  decision include `mcAnMuXi.hostname=<alias>` on the kernel command line. A
  host without an alias keeps the netboot default hostname `nixos`; no
  synthetic name is generated. `machines` is only a one-time seed for the
  initial database creation and never overrides runtime edits.
- A dedicated `mcAnMuXi-netboot-hostname` oneshot applies the cmdline alias
  after `systemd-hostnamed` and before `display-manager`. LightDM derives its
  Xauthority entry from the hostname when it starts the X server, so setting
  the alias from the long-running `Type=simple` reporter races with the first
  auto-login. The reporter still re-applies the hostname on every cycle.
- `rules` are evaluated in order, first match wins. A matcher supports `macs`
  (any NIC hits), `time` (`start`/`end` HH:MM, `weekdays` ISO 1-7, `tz` default
  `Asia/Shanghai`), and recursive `any` / `all` / `not`. An empty matcher
  matches everyone. Actions are `netboot` (boot directly), `menu` (iPXE menu
  with netboot and local entries), and `local` (try `sanboot`, then `exit`).
  The menu times out after `menuTimeout` seconds (10) to local boot; unmatched
  clients use `defaultAction` (`menu`).
- The menu uses a dark terminal-style palette defined with basic ANSI
  `cpair` pairs (black background, white text, cyan banner/separators, blue
  selection), a three-line `figlet -f digital "MCAnMuXi"` banner, the host
  label, `[n]`/`[l]` shortcut labels, and a timeout help line. iPXE collapses
  whitespace when it joins menu item text, so the banner, host label, and help
  line are `item --gap` entries with single spaces; keep the palette
  basic-only because the EFI text console does not decode 24-bit SGR colours.
- A force-next-boot entry is keyed by host (or an unknown MAC) and consumed by
  the next decision, booting netboot directly. Host, MAC, alias, conflict, and
  force state persist across service and server restarts.
- `amxcli` is the unified management command: `status [--json]`, `clients
  [--json] [--watch]`, `hosts list|show|alias|clear-alias|add-mac|remove-mac|
  move-mac|prune-local-macs|merge|split|dismiss-conflict`, `force <target>
  [--ttl]`, `wake
  <target> [--ssh] ...`, `ssh <target> [-- command...]`, and `completion
  bash|zsh|fish`. Targets resolve full or uniquely prefixed `host_id`, alias,
  or MAC. `move-mac` atomically transfers one MAC between hosts; `hosts show`
  combines persistent identity and current online registration. `amxcli wake`
  prints progress while waiting and `--ssh` uses the same SSH options as `amxcli
  ssh` (host-key checking disabled because netboot client host keys change each
  boot). Completions are installed for bash/zsh/fish and complete dynamic
  targets from the running control service.
- The legacy commands `mcAnMuXi-clients`, `mcAnMuXi-hosts`,
  `mcAnMuXi-wake`, and `mcAnMuXi-force-next-boot` remain as wrappers around the
  unified CLI. Management endpoints are restricted to loopback; decision and
  registration are open to the campus network.
- The inner netboot system has passwordless remote login for `nixos`
  (`PermitEmptyPasswords`, `PasswordAuthentication`, `KbdInteractiveAuthentication
  = false`, root SSH denied, and sshd PAM `allowNullPassword` enabled; `sudo` is
  passwordless from the installer profile).
  It posts its hostname, boot id, interface list (`name`, `mac`, `physical`,
  `wireless`; physical means `/sys/class/net/<name>/device` exists), physical
  wired MACs, and global IPv4 addresses every 15 seconds. Wireless interfaces
  are shown as `(wifi)` but never used for host identity, so Wi-Fi scan MAC
  randomization is harmless. `amxcli hosts prune-local-macs` removes stale
  locally-administered (random) MACs from an existing host record. `x11vnc` autostarts in XFCE bound to
  localhost (`-localhost -nopw`, port 5900) for
  `ssh -L 5900:127.0.0.1:5900 nixos@<IP>`. Wake-on-LAN is enabled by
  `systemd.network.links` for `en*`/`eth*` (matching `OriginalName`, as
  required by `.link` files), plus a boot oneshot
  `mcAnMuXi-netboot-wol` that scans `/sys/class/net/*` and runs
  `ethtool -s <iface> wol g` on every physical non-wireless interface, so
  renamed wired NICs are covered too.
- The client image is trimmed for debugging: no installer channel or
  documentation, `speechd`/`gvfs`/`tumbler` disabled, HMCL keeps only its Java
  21 runtime (JDK 25 removed), and squashfs still uses fast `zstd -6`
  compression. It keeps the hardware clock in local time
  (`time.hardwareClockInLocalTime = true`, matching Windows' default RTC
  handling).
- The inner system's default XFCE look is Plan A: a libadwaita-style dark
  desktop without a Windows clone. It includes `adw-gtk3` (`adw-gtk3-dark`,
  GTK3 port of libadwaita), `adw-xfwm4` (its compact
  `adw-gtk3-dark-small` xfwm4 titlebar theme, packaged in
  `pkgs/adw-xfwm4.nix`), `MoreWaita` icons plus `adwaita-icon-theme` cursors,
  and `Noto Sans` fonts. `/etc/xdg` ships first-run defaults for
  `xfce4/panel/default.xml`, the docklike settings
  (`xfce4/panel/docklike.rc`), XFCE `xsettings.xml`/`xfwm4.xml`, and
  `gtk-4.0/settings.ini`. The single bottom panel (36 px) runs
  `whiskermenu`, `docklike`, a transparent expanding separator, `systray`,
  `pulseaudio`, `notification-plugin`, and `clock`, left-to-right; docklike
  pins Firefox, HMCL, `xfce4-terminal`, and Thunar with blue bottom indicator
  bars. `programs.dconf` sets `org.gnome.desktop.interface` to
  `color-scheme=prefer-dark`, `gtk-theme=adw-gtk3-dark`,
  `icon-theme=MoreWaita`, cursor `Adwaita`, and the UI/document font
  `Noto Sans 10` plus monospace font `Noto Sans Mono 10`;
  `XDG_DATA_DIRS` includes the GSettings schema directories so GTK4/libadwaita
  apps resolve those keys. GTK stays on `adw-gtk3-dark`; xfwm4 uses
  `adw-gtk3-dark-small` for a smaller titlebar.
- The archive is `mcAnMuXi-netboot.tar` and is still expanded into
  `/home/nixos` by the inner system. The squashfs is fetched/seeded through the
  existing aria2 + opentracker path with `host_ip=<serverAddress>`.

## NixOS boot behavior

`modules/nixos/hardware/lvm-autoactivation.nix` is enabled by default. With
LVM, it patches the initrd copy of lvm2's `69-dm-lvm.rules` so the transient
`lvm-activate-<VG>.service` started by udev declares its own ordering against
switch-root:

- `Type=oneshot`, so the unit's start job completes when `vgchange` exits.
  This is required because `systemd-run` defaults to `Type=exec`, whose start
  job is finished at `execve()`.
- `IgnoreOnIsolate=yes`, so `initrd-cleanup`'s isolate does not stop the unit.
- `Before=initrd.target` and `Before=initrd-switch-root.target`, so the
  switch-root transaction waits for the activation to finish.

Without this, `initrd-cleanup` stops the transient unit mid-activation, leaves
`/run/lvm/vgs_online/<VG>` behind, and the stage-2 pvscan skips the VG, making
its mounts time out after 90 seconds. The stage-2 rule is left untouched, and
no stage-2 retry is added.

The rule is patched with `substituteInPlace --replace-fail`, so a change to
lvm2's rule text fails the build instead of silently disabling the fix. The
option is gated on `boot.initrd.services.lvm.enable`; LVM's normal
`event_activation`, `auto_activation_volume_list`, and per-VG/LV autoactivation
settings still apply. Disable it with
`my.nixos.hardware.lvmAutoactivation.enable = false`.

If a VG only completes after `initrd-cleanup` has already built the isolate
transaction, the `Before=` ordering cannot be applied retroactively. The unit
is still not stopped (`IgnoreOnIsolate`) and normally finishes while switch-root
runs; this window is intentionally not covered by a stage-2 retry.

`modules/nixos/hardware/mdadm-monitor.nix` is enabled by default and only
applies when `boot.swraid.enable` is true. NixOS warns and `mdmon` crashes when
`/etc/mdadm.conf` has neither `MAILADDR` nor `PROGRAM`; the module adds
`PROGRAM ${pkgs.coreutils}/bin/true` as a `mkDefault`, so a host that declares
its own `boot.swraid.mdadmConf` (for example `MAILADDR root`) keeps its
directives. Disable it with
`my.nixos.hardware.mdadmMonitor.enable = false`, or change the handler with
`my.nixos.hardware.mdadmMonitor.program`.

## Graphical configuration

`my.nixos.graphical.enable` turns on the shared graphical base: Avahi with
nss-mdns, PipeWire, fonts (Adwaita and Noto CJK defaults), input method support
(IBus; Phosh uses Stevia's built-in Rime Pinyin `('ibus','rime:cn')`, other
sessions use IBus/Rime), Bluetooth, rtkit, `programs.dconf`, `file-roller`, and
`resources`. Two orthogonal options
choose the product, while four assertions reject unsupported combinations:

```nix
my.nixos.graphical = {
  enable = true;
  type = "gnome";   # "gnome" | "denial" | "phosh": session/compositor only
  form = "desktop"; # "desktop" | "mobile": fixed system preset only
  monitorLayout = null; # Mutter/GDM data, desktop form only
  avatar = null; # user avatar image, installed as ~/.face (all forms)
};
```

`type` describes the session and its shell-specific behaviour; `form` selects a
fixed system preset and never describes the physical chassis (the Surface Pro
4 tablet is `denial` + `desktop`). There is no `apps` option and no per-feature
Flatpak/printing/ratbagd/boot switch.

CUPS with the `gutenprint`, `hplipWithPlugin` and `splix` drivers plus
`/var/lib/cups` persistence, Flatpak, ratbagd, and the `resources` system
package are shared across both forms. `form = "desktop"` additionally enables
GDM, the GDM dconf profile, and the desktop boot defaults (quiet console,
Plymouth, silent boot menu). `form = "mobile"` leaves GDM, Plymouth and those
boot defaults at their upstream defaults (off) and does not touch `boot.*`;
touch hosts keep full ownership of their boot configuration (unl0kr, kernel
cmdline, DTB).

Sessions:

- `"gnome"` enables `desktopManager.gnome`, excludes `gnome-tour`, and forces
  `gnome-software` off. GNOME's own `core-apps` remains enabled by default.
- `"denial"` enables `programs.denial` from the Denial flake input (pinned
  `nixpkgs` for its Flutter helper; compositor/shell use the host package set
  via the overlay). `denial` + `desktop` is selected from GDM's session menu.
  `denial` + `mobile` writes `DENIAL_SHELL_PROFILE=mobile` to
  `/etc/denial/session.conf` and starts `denial-session --start-locked` through
  greetd `initial_session` as `my.nixos.base.primaryUser`, adding that user to
  `input/render/video/audio`. Denial mobile is a runtime profile of the same
  Denial session, not a separate session; the Denial Nix flake currently only
  exposes `x86_64-linux` outputs.
- `"phosh"` enables `desktopManager.phosh` (user/group default to
  `my.nixos.base.primaryUser` with `mkDefault`), opens `core-apps` so no second
  phone app list is maintained, suppresses the upstream direct tty1
  `phosh.service`, and disables unused GNOME services (`gnome-initial-setup`,
  `gnome-remote-desktop`, `gnome-user-share`, `rygel`). Excluded packages are
  `gnome-tour`, `gnome-extensions-app`, and `gnome-software`. Phosh uses
  Stevia's built-in Rime completer for Chinese Pinyin (`('ibus','rime:cn')`)
  instead of the IBus-Rime engine (`pkgs/stevia` builds `stevia-rime` against
  `librime` with merged `rime-data` and `rime-ice` data). The module overlay
  maps `pkgs.stevia` to `stevia-rime` for nixpkgs' Phosh session OSK unit. The
  completer prewarms librime on a worker thread, logs under
  `.local/share/stevia/rime/log`, bundles the `en_US` hunspell dictionary, and
  uses `PosCompleter.set_selected_index` when available.
  Phosh is mobile only: `mobile` adds greetd/phrog with Stevia as greeter OSK
  (matching the session keyboard), installs `phosh-mobile-settings`, and adds
  the user to `input/render/video/audio`.

Assertions reject `gnome` + `mobile`, `phosh` + `desktop` (there is no Phosh
workstation form), `monitorLayout != null` with `mobile`, and `mobile` without
a `primaryUser`. `monitorLayout` installs a Mutter `monitors.xml` as
`/etc/xdg/monitors.xml` for GDM/GNOME/Denial; keep the layout path in the
consuming host (monitor serial numbers stay out of this repo). Never persist
`~/.config/monitors.xml` with impermanence: Mutter writes it via `rename()`,
which fails with `EBUSY` on a bind mount. Phosh uses `phocConfig` for outputs.
`avatar` installs the given image as `~/.face` through home-manager:
AccountsService falls back to `~/.face` for `IconFile` when no per-user icon
is recorded, so GDM, the lock screen and Stevia show it on both forms without
persisting `/var/lib/AccountsService` (tmpfs roots would drop it). Keep the
image path in the consuming host. Avatar changes made in GNOME Settings are
overwritten on the next activation.

The home-manager bundle in `modules/home/nixos/graphical/` is selected from
`osConfig.my.nixos.graphical`. Shared files (`alacritty`, `applications`,
`common`, `settings`, `theme`, `ghostty`) provide the common app set
(`alsa-utils`, `amberol`, `firefox`, `gnome-sound-recorder`, `kooha`,
`moonlight-qt`, `piper`, `waypipe`, `xwayland-satellite`), dconf defaults,
GTK/Qt theme, Ghostty/Alacritty configs, and persistence for
`.local/share/keyrings` (`dconf` is deliberately not persisted). Ghostty,
Alacritty, and kmscon share the GNOME
Console (kgx) 51 dark palette (`#1c1c1f` background, `#ffffff` foreground,
kgx 16-color palette, inverse cursor/selection).
`flatpak.nix` is shared across forms/types. `ibus-rime.nix` is imported only
when `graphical.type != "phosh"`, matching the system-side IBus-Rime engine,
and owns both the Rime config files and `.config/ibus/rime` persistence.
`gnome/` adds only GNOME Shell extensions and Mutter/Shell dconf.
`extensions.nix` locally adds shell version 51 to the `app-grid-wizard` and
`top-bar-organizer` metadata while upstream support is pending (Top Bar
Organizer MR !5; App Grid Wizard issue #16); drop the overrides once nixpkgs
ships 51-capable versions. `native-window-placement` is enabled with the
package overlay's !355 rewrite patch (see
`pkgs/native-window-placement-355.patch`); drop it once nixpkgs ships the
upstream rewrite. `clipboard-indicator` replaces `clipboard-history`: the
latter only records text (upstream is in maintenance mode, replaced by
Ringboard), while Clipboard Indicator also caches images with previews. Its
history is deliberately not persisted, so it clears on reboot.
`rounded-window-corners-native` (packaged in `pkgs/`, not yet in nixpkgs)
rounds non-libadwaita windows to match libadwaita corners/outline/shadow;
`sharp-windows = true` keeps them sharp at fractional scales and in the
overview. `blur-my-shell` blurs the panel, dash/overview, menus and windows.
`workstation.nix` is imported only for `desktop` form for heavy
creation/gaming/Windows packages (its x86-only pieces are filtered by host
platform); `phosh.nix` persists Epiphany/Evolution data plus Stevia's
`.local/share/stevia/rime`; `denial.nix` persists `.config/denial` and
`.local/state/denial` for the mobile form. GNOME Remote Desktop is not
managed: nixpkgs ships the daemon
dormantly without declarative config or a `graphical.target` want, so no RDP
listener exists.

## Darwin graphical

The macOS counterpart keeps the same vocabulary with no preset axis (Aqua is
the platform): `my.darwin.graphical.enable` replaces `my.darwin.desktop.enable`.
`systemDefaults.enable` defaults to `graphical.enable`, `headless.enable`
defaults to `!graphical.enable`, and Homebrew casks are gated by
`graphical.enable`. The home-manager Darwin side mirrors the option name with
`my.lib.darwinOn osConfig "graphical"`, `home/darwin/graphical-packages.nix`,
and the wallpaper file. Cross-platform consumers such as OpenCode use
`"graphical"` on both platforms; NixOS additionally checks `form == "desktop"`
when a workstation desktop package is intended.

## Graphical printing

With `form = "desktop"`, the base enables CUPS with the `gutenprint`,
`hplipWithPlugin`, and `splix` driver packages and adds `/var/lib/cups` to
`my.nixos.impermanence.extraDirectories`. Queues live in
`/var/lib/cups/printers.conf` and the PPDs in `/var/lib/cups/ppd`, so without
persistence a tmpfs root drops every queue on reboot. `/var/cache/cups` is
rebuilt by `cupsd` and is not persisted. `form = "mobile"` leaves CUPS and its
drivers off. The base always enables Avahi with `nssmdns4 = true`, because mDNS
discovery is shared and the public firewall surface stays sshd plus mDNS. Only
the IPv4 minimal nss-mdns module is enabled: mDNS printers rarely publish AAAA
records, and a stale link-local address is worse than no address. Without
nss-mdns, `getaddrinfo()` cannot resolve `*.local`, so CUPS rejects DNS-SD
printers with `Unable to connect to <name>.local:631: Name or service not
known`. Queues are not declared in Nix: add them once with GNOME Settings or
`lpadmin -p <name> -E -v ipp://<host>.local/ipp/print -m everywhere` (IPP
Everywhere covers AirPrint/Mopria printers, so no vendor driver is needed).
`services.printing.browsed` is only configured when printing is enabled, so
mobile sessions do not ship a stray cups-browsed, and its
`CreateIPPPrinterQueues` default stays `No`.

## kmscon console

`my.nixos.kmscon` configures the console and is enabled by default. Hosts
without a display must set `my.nixos.kmscon.enable = false`.

`dpi` is converted to `font-size` (cell height in pixels) with
`floor(11/72 * dpi + 0.5)`, since kmscon 10 dropped `font-dpi`. Setting
`font-size = 0` selects kmscon's auto sizing instead, which targets ~120 columns
and at least 40 rows and ignores physical DPI, so a 4K panel gets a 54px cell.

`font-name` is a single family: kmscon 10 falls back per glyph through
fontconfig, so CJK text and Nerd Font icons need no fallback list. The module
installs `nerd-fonts.adwaita-mono` and `noto-fonts-cjk-sans`; the latter is
also what `my.nixos.graphical` adds on graphical hosts, so a headless kmscon host
is not the odd one out.

`hwaccel` defaults to `hardware.graphics.enable`, so it is off on headless
hosts. A host can set `services.kmscon.config.hwaccel = false` to opt out of
the GL renderer. Per-monitor `mode` cannot be expressed through the Nix option,
so the module does not expose one.

## Zhaoxin C-960

`my.nixos.hardware.zhaoxin.enable` installs the full vendor stack; it has no
sub-switches:

- the `zx`/`zx_core` kernel modules with the vendor modprobe options;
- the VA-API backend (`zx_drv_video.so`) with `LIBVA_DRIVER_NAME=zx`;
- the vendor EGL/GLES stack, which implies `hardware.graphics.enable`;
- `/etc/environment.d/10-zhaoxin-gl.conf`, read by the systemd user manager,
  so every user session gets the stack, the GDM greeter included. Mesa's
  `50_mesa.json` stays after the vendor JSON as the glvnd fallback;
- the same environment on the `kmsconvt@` unit, because system services do not
  read `environment.d`. The child-env cleaner keeps the vendor stack out of the
  login session that kmscon spawns;
- `GSK_RENDERER=cairo`: GSK's GL renderer misrenders on the vendor driver, so
  GTK4 renders on the CPU while the shell and other GLES2 apps keep the vendor
  GL. Override it per command (`GSK_RENDERER=gl <command>`) to test.
- an overlay (active only while the module is enabled) replacing `pkgs.mpv`
  and `pkgs.waypipe` with Zhaoxin wrappers. Home Manager's `useGlobalPkgs`
  inherits the same package set, so a desktop `home.packages` entry for
  `waypipe` is wrapped too. The overlay is ordered with `lib.mkAfter` so
  `waypipe-c` keeps its pinned source package and `mpv` wraps the original.
  `waypipe-c` itself remains installed by the consumer as the raw C binary.

The runtime (`pkgs.zhaoxin-gl-runtime`) carries the vendor EGL JSON, a Mesa 21
`libgbm`, and four preloaded shims: glapi forwarding, the
`gbm_bo_create_with_modifiers2` dlsym filter, the EGL buffer-age guard, and the
child-env cleaner. `pkgs.zhaoxin-va-wayland-shim` is a separate `LD_PRELOAD`
shim for the `mpv` wrapper that redirects `vaGetDisplayWl` to the vendor DRM
display.

Use `zhaoxin-gl-env <command>` outside a graphical session (for example
`zhaoxin-gl-env mutter --headless --virtual-monitor 800x600`).

## Local LLM (Strata + Qwen4)

`my.nixos.strata.enable` runs the Strata inference engine
(`pkgs.strata`, pinned release tarballs) with a Qwen4-35B-A3B Unsloth
`UD-IQ4_XS` GGUF behind `serve/server.py` on `<host>:9931` (OpenAI and
Anthropic compatible).

- Options: `model` (only `qwen4-iq4xs`), `port` (9931), `host` (`127.0.0.1`),
  `context` (524288), `kv` (`q4_0`), `vramReserveMib` (2048, left free for the
  compositor), `memoryMax` (`48G`), `dataDir` (`/var/lib/strata`, added to
  impermanence `extraDirectories`). The endpoint reports the model id
  `Qwen4-35B-A3B-IQ4XS` and answers llama.cpp router-shaped `/models` and
  `/props`.
- Set `host = "0.0.0.0"` to serve tailnet clients (the tailnet module trusts
  `tailscale0`; the LAN interface stays firewalled). `my.nixos.llama-cpp` has
  the same `host` option on its fixed router port 9931.
- `apiKeyFile` on both modules enables authenticated access without putting
  the key in the store: the file is passed as a systemd credential
  (`LoadCredential`) and read at start. Strata exports it as `STRATA_API_KEY`
  and llama.cpp uses it via `--api-key-file`; Strata also disables its DNS
  rebinding Host check once a key is set. The consumer supplies the runtime
  path (for example a sops-nix secret).
- `strata-model-prepare.service` (oneshot, idempotent) verifies/downloads the
  three Hugging Face files into `dataDir/<model>`, then builds the engine's
  trunk40 view with `qwen4_split_gguf.py`, the pack with `iq_pack.py
  --compat-bf16`, and the 40x256 STRP expert profile
  (`pkgs/strata-qwen4-profile.py`). Seeding the directory skips the download.
- `strata.service` runs `serve/server.py` with `LimitMEMLOCK=infinity`,
  `MemorySwapMax=0` and `MemoryMax`.
- Vision is on: the run config carries `--vision` and a `vision` block that
  runs `strata-vision` on the CPU with the Unsloth `mmproj-BF16.gguf` (the
  reader Strata pins for this GGUF build; `gpu = false` saves ~1.2 GiB VRAM).
- The model is the i-quant GGUF, not Strata's own `.strata` packs: those need
  AVX-512 VNNI/VBMI on the CPU expert path, while i-quant kernels run on AVX2.
  `strata launch` does not know this model size, hence the hand-written run
  config.
- `pkgs.strata` only packages the Qwen4 `q4_lite` HIP engine for
  gfx1100/1101/1102 and the control bundle; it needs no host ROCm and patches
  the prebuilt binaries with `patchelf` (loader + `$ORIGIN` rpath, plus
  `libstdc++`/`libgcc_s` links and a `bin/strata-python` wrapper for zlib).

## waypipe-c (VA-API video)

`pkgs.waypipe-c` builds the C implementation of waypipe from the same 0.11.3
source tree as nixpkgs' Rust `waypipe`. The Rust port's video path uses Vulkan
Video only, so it cannot use VA-API; the C build enables libva VA-API and
dmabuf (`waypipe-c --version` reports `vaapi`). The Zhaoxin module wraps it as
`pkgs.waypipe` with `--video=h264,hw`; elsewhere add the raw `waypipe-c` to the
consuming configuration's packages.

Run `waypipe-c --video=h264,hw ssh ...` (equivalent to `--video h264,hw`):
`hw` selects VA-API decode on the local client and requests H.264 video from
the remote server. Local hardware decode requires the dmabuf width to be a
multiple of 16; otherwise waypipe falls back to software decode. FFmpeg derives
the VA display from the DRM render node, so no `vaGetDisplayWl` shim is needed.
The remote side must support video encoding (Rust waypipe 0.11 with Vulkan
Video, or `waypipe-c` with VA-API or libx264 software encode); otherwise it
sends uncompressed dmabufs and the local video decoder is not used. The package
overlay pins `waypipe-c`'s `waypipe` input to `prev.waypipe`, so a consumer
overlay replacing `pkgs.waypipe` with a wrapper does not break `waypipe-c`'s
version/source lookup.

## Packages requiring local files

Some packages use `requireFile` and therefore need local files at build time:

- `pkgs/zhaoxin`: the vendor Zhaoxin graphics driver `.deb`. The kernel
  module also drops the 10-bit plane formats: the vendor
  `DrmFormat2CBiosFormat()` only maps `ARGB2101010`, so compositors that pick
  `XRGB2101010` (GNOME/Mutter does) get their 10-bit buffer decoded as 8-bit
  ARGB and colors are corrupted. 8-bit scanout is forced until the mapping is
  fixed and tested.
  The kernel modules are installed through kbuild's `modules_install` so they
  are signed and get the `.ko.cer` certificates that nixpkgs' module aggregator
  concatenates into `modules.cer`. Do not copy the `.ko` files into `$out` by
  hand: the consuming system then fails to build with
  `cat: updates/zx.ko.cer: No such file or directory`.
- `modules/nixos/mcAnMuXi-netboot/`: the `mcAnMuXi-netboot.tar` archive and its
  Nix module, Python scripts, and iPXE asset.

## Verification

There is no CI, test suite, or devShell. Verify changes by building a consuming
host, and run `nix fmt` before committing.

## Documentation

This README and `AGENTS.md` are part of the public interface. Update them in the
same commit when outputs, required inputs, module behavior, package notes, or
the verification workflow changes.

## License

GPL-3.0-only. See `LICENSE`.
