# AGENTS.md

Reusable Nix module library. Consumed by personal private configurations through
the flake outputs `nixosModules`, `darwinModules`, and `homeModules` (plus the
`homeManagerModules` alias), along with `lib.my` and `formatter`.

## Layout

```
flake.nix                 ← outputs, inputs, formatter
lib/                      ← my.lib helpers; imported by all module outputs
common/nix-substituters.nix ← generic system substituters; imported by both
                            NixOS and Darwin base modules (single source,
                            keep it there — do not duplicate per platform)
modules/common/           ← shared home-manager wiring
modules/nixos/            ← NixOS modules under options.my.nixos.*
modules/darwin/           ← nix-darwin modules under options.my.darwin.*
modules/home/             ← home-manager modules under options.my.home.*
pkgs/                     ← nixpkgs overlay applied by nixos/darwin modules
```

## Module convention

All custom options live under `my`:

- NixOS: `options.my.nixos.<feature>`; read via `config.my.nixos.*`.
- Darwin: `options.my.darwin.<feature>`; read via `config.my.darwin.*`.
- Home-manager: `options.my.home.<feature>`; read via `config.my.home.*`.

A module's `config` block reads options via `config.my.*`, not the `my` argument
(which only carries `my.lib`).

## Network modules

`net.nix`, `rdu.nix`, `tailnet.nix`, `headscale.nix`, and `lan-gateway.nix`
keep the public surface small. `darwin/tailnet.nix` is the nix-darwin
counterpart of `tailnet.nix`:

- No domains, addresses, usernames, ports, private tag values, or Wi-Fi PSKs
  are hardcoded. The consumer supplies `loginServer`, `authKeyFile`, the ACME
  provider, the policy file, and the PSK environment file referenced by the
  `my.nixos.net` wireless profile (`psk = $<pskEnv>`, substituted by
  `ensureProfiles.environmentFiles`). Nodes register untagged and are owned by the preauth key's user;
  do not require tags on preauth keys. Both tailnet modules and
  `my.nixos.impermanence` stay opt-in (`enable = false` by default).
  `my.darwin.homebrew.user` defaults to `system.primaryUser` when set; keep that
  fallback so Darwin hosts do not repeat the same username.
- `tailnet.nix` requires an auth key; do not add an interactive-login fallback
  for declarative hosts, and do not pass `--advertise-tags`. It passes
  `--reset` so a stale flag cannot block registration, and passes
  `--accept-routes` in both the `up` and set flags: `up --reset` clears
  `RouteAll`, so the flag must be applied during registration, not only by the
  set-flags unit. It trusts `tailscale0` in the host firewall and does not
  enable Tailscale SSH. Do not bind services to a hardcoded tailnet IP: the
  address is assigned at registration. It persists `/var/lib/tailscale`: the
  machine key lives there, so without it an impermanent host registers as a new
  node after every reboot.
- `darwin/tailnet.nix` does the same for nix-darwin, where `services.tailscale`
  only starts tailscaled. A `launchd` oneshot waits for the auth key file and a
  daemon that answers `tailscale status --json` (plain `status` exits non-zero
  while logged out), then retries `tailscale up --reset --login-server ...
  --accept-routes --auth-key=file:<path>` until it succeeds, so
  sops-install-secrets and tailscaled can start in any order. Registration
  state lives under `/var/lib/tailscale` on APFS and survives reboots. MagicDNS
  is left to tailscaled, which installs the default resolver through `scutil`
  and `/etc/resolver`; do not hardcode resolver files for the magic domain.
- `headscale.nix` must keep `derp.urls = []`. Fetching the upstream DERP map
  reintroduces an external dependency and a startup failure when it is
  unreachable. The embedded DERP region replaces it.
- `headscale.nix` owns its certificate: it configures `security.acme` with
  `dnsProvider` and `environmentFile`, derives the certificate paths, and
  restarts Headscale on renewal. Residential lines usually cannot serve
  HTTP-01/TLS-ALPN-01 on 80/443, so DNS-01 is the only practical challenge.
  Keep the ACME paths, group, reload, port, and firewall internal.
- `lan-gateway.nix` is enable-only; routes come from the consumer through the
  internal `routes` option. It advertises individual `/32`s and must not
  advertise a whole LAN by default.
- `net.nix` writes the static profile through `ensureProfiles`; `wireless`
  switches it to `802-11-wireless` and keeps the PSK out of the store by
  referencing `$<pskEnv>` in `psk`, supplied by the consumer's
  `ensureProfiles.environmentFiles`. `routeMetric` and `mtu` are optional.
- `rdu.nix` owns the initrd link; its `interface`/`address`/`gateway`/`dns`
  default to `my.nixos.net` but must remain overridable so stage 2 and initrd
  can use different interfaces.
- `my.lib.mkHeadscalePolicy` must always emit `grants` (empty means deny all;
  omitted means allow all). Keep that distinction when changing the helper.

The graphical public firewall surface is sshd and mDNS. Keep it that way when
adding desktop services.

## Build machines

`modules/nixos/build-machine.nix` and `modules/darwin/build-machine.nix` use a
non-central declaration model: builder hosts declare their own role and
`hostName`, and clients discover them through
`my.lib.queryBuildMachines`. Keep it that way:

- No central builder registry, no `tailnetDomain` option, and no hardcoded
  domains, addresses, users, or keys. The consumer supplies `hostName`,
  `publicHostKey`, `authorizedKeys`, and `sshKeyFile` (or its SOPS path).
- The internal `exports` option on each module is the normalized machine list;
  `queryBuildMachines` reads it from both `nixosConfigurations` and
  `darwinConfigurations` and skips the querying hostname. It must stay lazy:
  querying Darwin configs from a NixOS eval previously risked cycles through
  the home opencode module; verify `nix eval ...config.nix.buildMachines` on
  both sides after changing the query.
- `my.nixos.buildMachine.enable` and `my.darwin.buildMachine.enable` are client
  switches and default to true; hosts opt out with `enable = false`.
  `builder.enable` is the host role and stays opt-in. Keep assertions for
  missing `hostName`, `publicHostKey`, `authorizedKeys`, `uid` (Darwin), and
  `sshKeyFile` when remote machines are discovered.
- A host with `builder.enable` must filter discovered remote builders whose
  `systems` contain its own host platform out of its own `nix.buildMachines`;
  this keeps builder-host local-system builds local. Do not implement this by
  adding `localhost`/`local` as a remote builder: Nix always prefers remote
  builders and has no local speed-factor setting, and a localhost fakeSSH
  builder deadlocks on the output lock (NixOS/nix#2029; local-speed-factor is
  still an open request #2457). Non-builder clients keep all discovered
  builders so clients still distribute. Remote builders for other systems
  remain on builder hosts, and Darwin's `linuxBuilder` stays advertised metadata
  for the consumer's local Linux backend entry.
- Builder hosts should set an explicit integer `nix.settings.max-jobs` and
  advertise matching `builder.maxJobs` where appropriate; do not rely on
  `"auto"` when documenting local concurrency, though no localhost entry is
  synthesized.
- Do not advertise features that do not exist: a real Linux host may advertise
  `benchmark big-parallel kvm nixos-test` only if `/dev/kvm` exists; Darwin
  hosts use `apple-virt benchmark big-parallel nixos-test`. Keep client entries
  aligned with the builder's actual capabilities.
- `my.darwin.buildMachine.linuxBuilder` advertises a Linux builder backend for
  additional systems (normally `aarch64-linux`) and must not hardcode a VM
  backend: consumers configure the backend on the host, for example via
  `input-output-hk/nix-linux-builder` and Nix's `external-builders` feature or
  a dedicated builder VM. By default the client build entry points at the
  host's sshd (`builder.sshUser`); the optional `hostName`, `port`, `sshUser`,
  and `publicHostKey` fields override the transport for a separate endpoint
  (such as a VM SSH port) without changing `builder`.
- `my.nixos.webProxy` is the optional 443 entry point for loopback web
  services on a host (shared ACME wildcard, Nginx vhosts by subdomain). It
  opens no LAN/WAN firewall ports; the tailnet module's trusted
  `tailscale0` is the boundary. Service names are published through
  `my.nixos.headscale.dynamicRecords`, whose generator resolves each target
  hostname to its *current* tailnet IPs at runtime and atomically writes
  `extra_records_path` (merged with the static `extraRecords`, because the
  file replaces them). Never hardcode a `100.64.x.x` address in a consumer
  config: declare names and target hostnames only. The generator runs as a
  headscale `ExecStartPre` (static-only is valid then), after `tailscaled`,
  and on a timer; keep the output sorted and stable so the file hash does
  not churn.
- `my.nixos.comin` wraps upstream comin for GitOps deploys: consumers supply
  the remote URL and a read-only token file (SOPS); keep the default finite
  `buildAttemptsLimit` so a broken commit cannot retry forever.
- `my.nixos.attic` declares the cluster Attic binary cache server role and
  `atticClient` (NixOS/Darwin) discovers it through `my.lib.queryAtticServers`.
  Keep secrets out of this public repo: the JWT environment file, push token
  file and post-bootstrap cache `publicKey` come from the consumer. The
  NixOS/Darwin client's `watchStore` runs `attic watch-store` as root with
  `--ignore-upstream-cache-filter` so both local builds and upstream
  substitutes are archived (systemd on NixOS, launchd on Darwin). Attic has
  no pull-through proxy.
- Set `nix.settings.builders-use-substitutes = true` on clients and keep the
  builder ssh key and host key check enabled. The Darwin `nix-builder` user
  needs an explicit `uid`, a real shell (for example `/bin/zsh` so Nix's PATH
  is present over non-interactive SSH), `isHidden`, and
  `openssh.authorizedKeys.keys`, and must be listed in `users.knownUsers`:
  nix-darwin's user creation script skips users not in `knownUsers` (and is
  not generated at all when the list is empty), so omitting it leaves the
  account uncreated and remote SSH fails with no obvious config error. The
  hidden `nix-builder` user is also not in the Administrators group, so macOS'
  SSH Service ACL (`com.apple.access_ssh` via `pam_sacl`) rejects it with
  `fatal: Access denied for user nix-builder by PAM account configuration
  [preauth]`. Consumers must allow it via `services.openssh.allowUsers` (keep
  their own admin user in the list) or by adding it to `com.apple.access_ssh`.

## Interactive shell

The interactive prompt and aliases live in `modules/home/base.nix` (they mirror
NixOS' `/etc/bashrc`), so NixOS and Darwin shells are identical.
`modules/darwin/bash.nix` only provides the system-wide bash and its
completions; do not put `PS1` there again. Likewise, do not re-enable bash,
tmux, or add `fastfetch` in feature modules — `base.nix` and `tmux.nix`
already provide them.

## System status

`modules/home/tmux.nix` sets `terminal = "tmux-direct"` so panes get 24-bit
direct-color terminfo instead of Home Manager's legacy `screen` default; open a
new tmux server/pane after changing it. `pkgs/system-status` feeds tmux'
`status-right` (set in `modules/home/tmux.nix`, so NixOS and Darwin share it). It is one-shot by design: tmux forks it on every
refresh. CPU and network come from `libstatgrab`'s `statgrab -n`, which reports
the same keys on Linux and Darwin — do not add `uname` branches or call system
tools such as `top`/`vm_stat`/`netstat`. Memory is the one exception: Linux
reads `MemTotal - MemAvailable` from `/proc/meminfo`, matching GNOME System
Monitor and procps `free`; libstatgrab's `mem.used` is
`MemTotal - (MemFree + Cached)` and counts mlocked/unevictable cache as free.
Darwin keeps statgrab's `mem.used`. CPU and network are deltas between runs, so
the last counters live in `${XDG_RUNTIME_DIR:-${TMPDIR:-/tmp}}/system-status-$(id -u)/state-<key>`,
keyed by the tmux server (`$TMUX` without the session field) and cached for one
second so multiple clients or sessions do not sample concurrently. The Nerd
Font icons must stay as raw byte escapes (`CPU_ICON=$'\xEF\x92\xBC'`);
`\u` escapes are left verbatim under a C locale and literal codepoints get
lost when the file is rewritten.

## Local LLM (Strata + Qwen4)

`modules/nixos/strata.nix` and `pkgs/strata.nix` run Strata with a Qwen4-35B-A3B
Unsloth `UD-IQ4_XS` GGUF (`my.nixos.strata.*`). Keep these invariants:

- The model must stay an Unsloth i-quant GGUF. Strata's own `.strata` packs are
  Q2_0 canonical and their CPU expert kernel needs AVX-512 VNNI/VBMI; the
  i-quant kernels run on AVX2. `strata launch` does not know this model size,
  so the module writes the `qwen4exp` run config for `serve/server.py` itself.
- The engine tarball needs the `patchelf` loader/rpath fix, `libstdc++` and
  `libgcc_s` beside the binary (the `libamd_comgr` dlopen fails otherwise), and
  `rocblas/`, `hipblaslt/`, `tuning/` next to it. The bundled CPython needs
  `zlib` on `LD_LIBRARY_PATH` for numpy, hence `bin/strata-python`.
- `strata-control/data/expert-profile.bin` is 48x512 (Flash-Next); Qwen4 needs
  the 40x256 STRP file generated by `pkgs/strata-qwen4-profile.py`.
- Model files live in `dataDir` (`/var/lib/strata`), not in the Nix store; the
  prepare unit is idempotent and can be skipped by seeding the directory.
- `my.nixos.strata.host` and `my.nixos.llama-cpp.host` default to `127.0.0.1`.
  Consumers opt in to tailnet access with `"0.0.0.0"`; do not hardcode a
  tailnet IP (it is assigned at registration). The tailnet module already
  trusts `tailscale0`, so the LAN stays blocked without an allow rule.
- `apiKeyFile` on both modules is a runtime path loaded through a systemd
  credential, never a store path. llama.cpp's service is `DynamicUser`, so the
  key reaches `--api-key-file` via `/run/credentials/llama-cpp.service/...`;
  Strata's start wrapper exports `STRATA_API_KEY` from the credential because
  it only accepts the key through its environment or CLI. Do not put keys in
  the run config JSON or as literal service arguments.

## Paths

Public modules use relative imports. Do **not** add a repo-root helper such as
`my.lib.fromRoot`; this library may be imported from a flake input, where the
consumer's repo root is different.

## Secrets policy

This repository must remain completely decoupled from secrets:

- No `sops-nix` input or imports.
- No `.sops.yaml`, `secrets/` directory, or encrypted files.
- No hardcoded secret paths or secret values.
- Modules may accept paths/values through options (for example
  `sshKeyFile`, `hostKeys`); the consumer wires SOPS.

`hostKeys` in `rdu.nix` is a generic path list and is not SOPS coupling.

## Boot workarounds

`modules/nixos/hardware/lvm-autoactivation.nix` is on by default and must stay
imported via `hardware/default.nix`. It patches the initrd copy of lvm2's
`69-dm-lvm.rules` so the udev-started `lvm-activate-<VG>.service` runs as
`Type=oneshot` (the start job tracks `vgchange`, not `execve()`), sets
`IgnoreOnIsolate=yes` (so `initrd-cleanup`'s isolate does not kill it), and is
ordered `Before=initrd.target` / `Before=initrd-switch-root.target` (so
switch-root waits for the activation). Do not pass `--property=Type=...`: it
conflicts with `systemd-run`'s own default `Type=exec`; use
`--service-type=oneshot`. The patch is initrd-only because
`initrd-switch-root.target` does not exist in stage 2, and do not add a stage-2
`vgchange` retry back. The rule is generated from
`${config.services.lvm.package}` with `substituteInPlace --replace-fail`, so lvm2
rule changes fail the build rather than silently disabling the fix.

`modules/nixos/hardware/mdadm-monitor.nix` is on by default and must stay
imported via `hardware/default.nix`. It is gated on `boot.swraid.enable` and
supplies a `PROGRAM` for mdadm's monitor via `mkDefault`, so hosts that set
`boot.swraid.mdadmConf` keep their own `MAILADDR`/`PROGRAM`. Without either
directive, `mdmon` crashes and NixOS warns.

## Display configuration

`my.nixos.graphical.enable` is the shared graphical base: Avahi with nss-mdns,
PipeWire, fonts (Adwaita/Noto CJK defaults), input method support
(IBus; Phosh uses Stevia's built-in Rime Pinyin `('ibus','rime:cn')`, other
sessions use IBus/Rime), Bluetooth, rtkit, `programs.dconf`, `file-roller`,
and `resources`. The public surface is two
orthogonal options plus host data: `type = "gnome" | "denial" | "phosh"`
(session or compositor only), `form = "desktop" | "mobile"` (fixed system
preset only), `monitorLayout`, and `avatar`. There are deliberately no `apps`,
`flatpak.enable`, `printing.enable`, `ratbagd.enable`, or `boot.enable`
switches, and no legacy `my.nixos.desktop` alias.

Shared shell-independent services install for both forms: CUPS with
`gutenprint`/`hplipWithPlugin`/`splix` drivers and `/var/lib/cups` persistence,
Flatpak, ratbagd, and `resources`; Avahi stays on with `nssmdns4 = true` as the
only allowed mDNS public surface. `form = "desktop"` adds GDM, the gdm dconf
profile, and the desktop boot defaults (quiet console, Plymouth, silent boot
menu); `form = "mobile"` leaves GDM/Plymouth/desktop boot defaults at their
upstream defaults (off) and writes no `boot.*` keys, so touch hosts own their
boot, DTB and unl0kr configuration completely. `form` is not a chassis
classification: SP4 is a tablet on `denial` + `desktop`; PAGANI is `phosh` +
`mobile`.

`type` owns session-specific behaviour:

- `"gnome"` enables `desktopManager.gnome`, excludes `gnome-tour`, and forces
  `gnome-software` off. Upstream `core-apps` stays on by default.
- `"denial"` enables `programs.denial` (Denial's pinned `nixpkgs` is only for
  its Flutter helper; the overlay aligns the compositor/shell with the host).
  `desktop` uses GDM's session menu. `mobile` writes
  `DENIAL_SHELL_PROFILE=mobile` to `/etc/denial/session.conf` and starts
  greetd `initial_session` with `denial-session --start-locked` as
  `primaryUser`, adding `input/render/video/audio` groups. Denial mobile is a
  runtime profile of the same session, not a new `type`; the Denial flake
  currently exposes only `x86_64-linux`.
- `"phosh"` enables `desktopManager.phosh` (user/group default to
  `primaryUser` via `mkDefault`), explicitly enables `core-apps` (the Phosh
  module itself only enables core-shell/core-os-services), suppresses the
  direct `systemd.services.phosh.wantedBy`, disables `gnome-initial-setup`,
  `gnome-remote-desktop`, `gnome-user-share`, and `rygel`, and excludes
  `gnome-tour`, `gnome-extensions-app`, and `gnome-software`. Phosh prefers
  Stevia's built-in Rime completer for Chinese (`('ibus','rime:cn')`), built
  via `pkgs/stevia` (`stevia-rime` with `librime` and merged `rime-data` +
  `rime-ice` data), so no IBus-Rime engine is installed for this type. The
  module overlay maps `pkgs.stevia` to `stevia-rime` because nixpkgs' Phosh
  module installs `pkgs.stevia` directly for the session OSK. The completer
  prewarms librime on a worker thread, logs under
  `.local/share/stevia/rime/log`, bundles the `en_US` hunspell dictionary, and
  uses `PosCompleter.set_selected_index` when available. Phosh is mobile
  only: `mobile` adds greetd/phrog with `stevia` as the greeter OSK (matching
  the session keyboard), installs `phosh-mobile-settings`, and adds the
  session user to `input/render/video/audio`.

Assertions reject `gnome` + `mobile`, `phosh` + `desktop` (there is no Phosh
workstation form), `monitorLayout != null` + `mobile`, and `mobile` with an
empty `primaryUser`. `monitorLayout` remains Mutter/GDM-specific; never persist
`~/.config/monitors.xml` with impermanence (rename onto bind mount fails with
EBUSY). Phosh outputs use `phocConfig`. `avatar` installs an image as
`~/.face` via the home graphical module (both forms): AccountsService
defaults `IconFile` to `~/.face` when no icon is recorded in
`/var/lib/AccountsService/users/`, so every greeter picks it up without
persisting AccountsService state; GNOME Settings avatar changes are
overwritten on the next activation. It is not `~/.face.icon`: only
direct-reading greeters (e.g. SDDM) use that path, and no session here does.

The home-manager `desktop` hierarchy is renamed to
`modules/home/nixos/graphical/` and gated by
`my.lib.on osConfig "graphical"`. Shared modules (`alacritty`, `applications`,
`common`, `settings`, `theme`, `ghostty`) provide the cross-form common
app set (`alsa-utils`, `amberol`, `firefox`, `gnome-sound-recorder`, `kooha`,
`moonlight-qt`, `piper`, `waypipe`, `xwayland-satellite`), dconf/theme/Ghostty/
Alacritty and persist `.local/share/keyrings` (`dconf` is deliberately not
persisted). Ghostty,
Alacritty, and kmscon share the GNOME Console (kgx) 51 dark palette (`#1c1c1f`
background, `#ffffff` foreground, kgx 16-color palette, inverse cursor/
selection). `flatpak.nix` is also shared across forms/types.
`ibus-rime.nix` is imported only for `graphical.type != "phosh"`, matching the
system-side IBus-Rime engine, and owns both the Rime config files and
`.config/ibus/rime` persistence. Phosh has no IBus-Rime engine/config; its
`phosh.nix` persists Epiphany/Evolution data plus Stevia's
`.local/share/stevia/rime`. `gnome/` keeps only GNOME Shell/extensions and
Mutter/Shell dconf. `extensions.nix` locally adds shell version 51 to the
`app-grid-wizard` and `top-bar-organizer` metadata while upstream support is
pending (Top Bar Organizer MR !5; App Grid Wizard issue #16); drop the
overrides once nixpkgs ships 51-capable versions. `native-window-placement` is
enabled with the package overlay's !355 rewrite patch (see
`pkgs/native-window-placement-355.patch`); drop it once nixpkgs ships the
upstream rewrite. `clipboard-indicator` replaced `clipboard-history` (which
only records text; upstream is in maintenance mode for Ringboard):
Clipboard Indicator also caches images with previews from its panel menu,
and its history under `~/.cache/clipboard-indicator@tudmotu.com/` is
deliberately not persisted, so it clears on reboot; do not run two clipboard
extensions at once. `rounded-window-corners-native` is packaged in `pkgs/`
(not yet in nixpkgs) and rounds non-libadwaita windows to libadwaita
corners/outline/shadow, with `sharp-windows = true` for fractional scales
and the overview. `blur-my-shell` blurs the panel, dash/overview, menus and
windows; it touches the same window actors as the rounded-corners effect,
so change one at a time when debugging visuals.
`workstation.nix` (with OBS merged in) stays desktop-only for heavy
creation/gaming/Windows packages; its x86-only packages are guarded by
`stdenv.hostPlatform.isx86_64`, so an aarch64 desktop form still evaluates
without x86-only apps. `denial.nix` persists `.config/denial` and
`.local/state/denial` for mobile. Do not reintroduce a curated phone app list.
GNOME Remote Desktop stays unmanaged; Phosh explicitly disables its dormant
service set.

GNOME Remote Desktop is not managed here. Current nixpkgs enables the
`gnome-remote-desktop` package and links its units through
`services.gnome.core-os-services` whenever the GNOME desktop manager is on;
with no declarative `grd.conf` and no `graphical.target` want the daemon stays
dormant and no RDP listener exists. Do not re-add the pin or the service wiring
without a product decision.

## Darwin graphical

`my.darwin.desktop` is renamed to `my.darwin.graphical` with no new options or
preset axes (Aqua is the platform). `systemDefaults.enable` still defaults to
`graphical.enable`, `headless.enable` defaults to `!graphical.enable`, and
Homebrew casks stay gated by `graphical.enable`. Home-manager Darwin mirrors
the option name through `my.lib.darwinOn osConfig "graphical"` in
`home/darwin/default.nix` and `wallpaper.nix`; `desktop-packages.nix` becomes
`graphical-packages.nix`. Cross-platform consumers such as OpenCode use
`"graphical"` on both platforms; NixOS additionally checks
`form == "desktop"` for workstation/desktop-package inclusion. Do not add
`type`/`form` to Darwin.

## Graphical printing

The shared graphical base enables CUPS with the driver packages for both
forms and adds `/var/lib/cups` to `my.nixos.impermanence.extraDirectories`,
keeping queues (`printers.conf`) and PPDs across a tmpfs reboot;
`/var/cache/cups` is rebuilt by `cupsd` and is not persisted. The base always
enables Avahi with `nssmdns4 = true`, because the public firewall surface
stays sshd plus mDNS. Only nss-mdns4 is enabled: mDNS printers rarely publish
AAAA records, and an IPv6 minimal module can hand out a stale link-local
address. Without it, `getaddrinfo()` cannot resolve `*.local`, so CUPS rejects
DNS-SD printers with `Unable to connect to <name>.local:631: Name or service
not known`. `services.printing.browsed` is configured because printing is
enabled for both forms, and its `CreateIPPPrinterQueues` default stays `No`.

## kmscon console

`my.nixos.kmscon` is enabled by default; hosts without a display set
`my.nixos.kmscon.enable = false`. It writes `services.kmscon.config`, the RFC42
freeform API: `services.kmscon.fonts`, `extraConfig` and `hwRender` no longer
exist, and `term` is now a key inside `config`.

`dpi` becomes `font-size` through `floor(11/72 * dpi + 0.5)`, because kmscon 10
removed `font-dpi` and redefined `font-size` as the cell height in pixels. Do
not switch to `font-size = 0`: that enables kmscon's auto sizing
(`terminal_get_auto_font_size()` in `src/terminal.c`), which targets ~120
columns and at least 40 rows and ignores physical DPI, so a 4K panel gets a
54px cell. Any font zoom also leaves that mode for good.

`font-name` stays a single family. kmscon 10 resolves missing glyphs per glyph
against fontconfig's sorted set (`find_fallback()` in
`src/font/font_freetype.c`), so CJK text and Nerd Font icons need no fallback
list. The module installs `nerd-fonts.adwaita-mono` and
`noto-fonts-cjk-sans`; nixpkgs also force-installs `hack-font` as a monospace
fallback on top. Do not rely on `my.nixos.graphical` for the CJK font: headless
kmscon hosts do not enable the desktop module, and would render CJK as boxes.

`hwaccel` is `lib.mkDefault config.hardware.graphics.enable`, which matches the
nixpkgs assertion that hardware acceleration requires
`hardware.graphics.enable` and keeps it off on headless hosts. A host can set
the key to `false` directly to opt out of the GL renderer.

There is no `mode` option: kmscon 10.1 made `mode` repeatable and per monitor,
and the freeform attribute set cannot express repeated keys.

## Homebrew

`homebrew.onActivation.cleanup` is `"zap"`: packages not declared in the
generated Brewfile are removed on activation.

## Required consumer inputs

The modules reference the consumer's `inputs` for `home-manager`,
`impermanence`, `lanzaboote`, `nix-flatpak`, `gamemaker-flake`, `erosanix`,
`prelude`, `nix-homebrew`, `homebrew-core`, and `homebrew-cask`. Keep the
README input list in sync.

## Format

`nix fmt` (nixfmt-tree, `strict = true`, `width = 80`). Do not call `nixfmt`
directly.

## Verification

No CI, tests, devShell, or flake checks. Verify by building a consuming host;
`nix flake show` only checks the output shape.

## Zhaoxin GL stack

`pkgs/zhaoxin/gl/` provides `zhaoxin-gl-vendor` (unpacked EGL/GLX/glapi
libraries and the DRI driver), `zhaoxin-mesa21-gbm` (Mesa 21 `libgbm`),
`zhaoxin-va-wayland-shim` (mpv's `vaGetDisplayWl` to DRM redirect) and
`zhaoxin-gl-runtime` (the shims and `zhaoxin-gl-env`).
`modules/nixos/hardware/zhaoxin.nix` owns the only switch,
`my.nixos.hardware.zhaoxin.enable`, and installs the kernel modules, VA-API and
the GL stack together. It also adds a `lib.mkAfter` overlay while enabled,
replacing `pkgs.waypipe` with `waypipe-c --video=h264,hw` and `pkgs.mpv` with a
wrapper that preloads `zhaoxin-va-wayland-shim` and defaults to VA-API on
Wayland. Home Manager's `useGlobalPkgs = true` inherits the specialisation's
package set, so its desktop `waypipe` package becomes the same wrapper;
`waypipe-c` remains the raw binary. Keep the overlay after the package overlay:
`waypipe-c` is pinned to `prev.waypipe`, and the wrapper calls `prev.mpv` to
avoid recursion. It writes `/etc/environment.d/10-zhaoxin-gl.conf` for
user sessions and the same environment onto the `kmsconvt@` unit, because
system services never read `environment.d`. That unit block only exists when
`services.kmscon` is enabled with `hwaccel` on: kmscon's `drm3d` backend is the
only consumer, and the `libzx-hide` preload must not reach a process that keeps
hardware acceleration off. Keep Mesa's `50_mesa.json` after the vendor JSON so
glvnd can fall back.

`GSK_RENDERER=cairo` is hardcoded: GSK's GL renderer still misrenders on the
vendor driver, while the Cairo renderer is correct. Do not remove it without
checking Text Editor and Nautilus; the shell and other GLES2 apps keep the
vendor GL either way. Override it per command to test.

## waypipe-c

`pkgs/waypipe-c.nix` builds the C implementation of waypipe from the same
source and version as nixpkgs' `waypipe` (`waypipe.version`/`waypipe.src`),
with meson `-Dbuild_c=true -Dbuild_rs=false`, video, VA-API, dmabuf, lz4 and
zstd enabled, and man pages/tests disabled. Keep `ffmpeg_8`: FFmpeg 9 dropped
`AVVulkanDeviceContext` fields that waypipe 0.11 still compiles against. The C
implementation is what supports VA-API (`waypipe-c --version` lists `vaapi`);
nixpkgs' Rust `waypipe` is Vulkan Video only. The package overlay pins
`waypipe = prev.waypipe` so a later override of `pkgs.waypipe` with a wrapper
does not become `waypipe-c`'s source/version input; without that pin,
`waypipe-c` fails with `attribute 'version' missing`. Consumers can wrap it as
`pkgs.waypipe` while keeping raw `waypipe-c` available.

In C waypipe, `--video=h264,hw` sets `prefer_hwvideo`, enabling VA-API decode
plus VPP output conversion on the local client and VA-API encode on the remote
server (falling back to libx264 if VA-API encode setup fails). The client
propagates `--video=h264,hw,bpf=...` to the remote in ssh mode. Local hardware
decode falls back to software when the dmabuf width is not a multiple of 16
(`pad_hardware_size`). The VA display is derived from the DRM render node via
FFmpeg, so no `vaGetDisplayWl` shim is required.

## Local files

`pkgs/zhaoxin` and `modules/nixos/mcAnMuXi-netboot/default.nix` use
`requireFile`. The netboot module expects `mcAnMuXi-netboot.tar`; both only
need the local file when the affected derivation is built.

## mcAnMuXi netboot

Keep pixiecore in charge of ProxyDHCP/TFTP and only pass a custom embedded iPXE
through `--ipxe-efi64`; do not replace it with dnsmasq without reproducing its
ProxyDHCP/BINL behavior. Build `ipxe-legacy.efi`, not full `ipxe.efi`: the
all-drivers build pulls in the USB stack and takes over USB host controllers,
which breaks firmware USB keyboards on some AMI/Dell machines (iPXE issue
#1643). `modules/nixos/mcAnMuXi-netboot/netboot.ipxe` retries DHCP,
collects every `netN/mac`, determines `boot_mac`/`boot_if` from the configured
interface after DHCP, best-effort detects the firmware PXE interface from
cached DHCP as `pxe_mac`/`pxe_if`, and uses `chain --replace --autofree` so the
decision script is top-level and its `exit` can fall back to the firmware boot
order. The control server logs those values and appends
`mcAnMuXi.boot_mac`, `mcAnMuXi.boot_if`, and optional `mcAnMuXi.pxe_mac`/
`mcAnMuXi.pxe_if` to the kernel cmdline; the `_if` values are iPXE `netN`
names, so map the MAC to Linux interface names in the OS.
The decision/registration API and client side are implemented with Python
stdlib (`modules/nixos/mcAnMuXi-netboot/{control,ctl,register}.py`); there is
no curl dependency. The unified
`amxcli` command covers status, clients, host management, force/wake, SSH, and
shell completion output; the legacy `mcAnMuXi-*` commands are wrappers around
it. Targets accept full or uniquely prefixed `host_id`, alias, or MAC; MAC
movement is atomic. Wireless interfaces are display-only for identity (the
server also recognizes legacy `wl*`/`wlan*`/`ath*`/`ra*` names); Wi-Fi scan
MAC randomization may stay enabled, and `amxcli hosts prune-local-macs` cleans
stale random MACs. The control service owns the persistent host database and
`force-next-boot` state under `/var/lib/mcAnMuXi-netboot/state` (persisted by
`my.nixos.impermanence.extraDirectories`) and restricts management endpoints
to loopback. Host identity is a generated `host_id` with a unique physical MAC
index and optional unique alias; unknown hosts are auto-created, multi-MAC
registrations attach to a single matched host, and multi-host matches are
recorded as conflicts instead of silent merges. `alias` is only emitted as
`mcAnMuXi.hostname=` when set; unaliased hosts stay `nixos`. `machines` is
only a first-database seed. `mcAnMuXi-netboot-hostname` is a oneshot that
applies the cmdline alias after `systemd-hostnamed` and before
`display-manager`: LightDM derives its Xauthority entry from the hostname when
it starts the X server, so waiting for the `Type=simple` reporter races with
the first auto-login. The reporter still re-applies the hostname each cycle.
Every local-boot path uses `sanboot --no-describe
--drive 0x80 || exit` (first local disk, then firmware fallback). Mount paths
and the archive name must stay `mcAnMuXi-netboot` (not `mcc-netboot`): the
archive is a fixed-output `requireFile`, so renaming changes its store path and
requires re-adding the renamed file to the store.
The menu in `ipxe_script` (`control.py`) uses a dark basic-ANSI `cpair` palette,
a three-line `figlet -f digital "MCAnMuXi"` banner (regenerate with
`nix run nixpkgs#figlet -- -f digital "MCAnMuXi"`), and `[n]`/`[l]` shortcut
labels. iPXE splits menu text on whitespace and `concat_args()` rejoins tokens
with single spaces, so keep the banner, host label, and help hints on
`item --gap` lines without multi-space padding. Keep the palette to basic ANSI
colours through `cpair`: the default EFI text console handles basic SGR codes
and misparses 24-bit RGB sequences, which require `efifb` via `console`.
Shortcuts are case-sensitive, so the visible labels match the lowercase keys.

The client netboot system relies on the installer profile for empty `nixos`
passwords/passwordless sudo, overrides `PermitRootLogin` to `no`, and requires
`PermitEmptyPasswords` plus `PasswordAuthentication` and sshd PAM
`allowNullPassword` for prompt-free `ssh nixos@<IP>`. `x11vnc` is localhost-only and intended to be tunneled over SSH.
Wake-on-LAN uses `.link` files rather than fixed interface names; BIOS/UEFI
and NIC WoL support remain per-machine firmware settings. The netboot client
sets `time.hardwareClockInLocalTime = true` (Windows-compatible local RTC,
safe for `Asia/Shanghai`), ships a libadwaita-style XFCE default based on
`adw-gtk3`, `adw-xfwm4` (overlay package in `pkgs/adw-xfwm4.nix`), `MoreWaita`
icons, and `Noto Sans`, and trims image weight by disabling the installer
channel/docs, `speechd`, `gvfs`, and `tumbler` and keeping only the Java 21
HMCL runtime. Keep squashfs compression at `zstd -6` during debugging; raising
it is deferred until feature work settles.

The XFCE look is driven by system-wide `/etc/xdg` defaults plus dconf; user
changes still land in the home directory and override them. The bottom 36 px
panel is a single full-width panel with plugin ids in order:
`whiskermenu`, `docklike`, a transparent expanding `separator`, `systray`,
`pulseaudio`, `notification-plugin`, and `clock`. Use the plugin package
desktop-file basenames: the volume plugin is `pulseaudio` (not
`pulseaudio-plugin`). `docklike.rc` sets blue bottom indicator bars and pins
`/run/current-system/sw/share/applications/{firefox,HMCL,xfce4-terminal,thunar}.desktop`.
`xsettings.xml` sets `adw-gtk3-dark`, `MoreWaita`, and `Noto Sans`;
`xfwm4.xml` sets title layout `O|HMC` and the `adw-gtk3-dark-small` xfwm4
theme; `gtk-4.0/settings.ini`
covers GTK4 apps, and `programs.dconf.profiles.user.databases` writes
`org/gnome/desktop/interface` (`color-scheme=prefer-dark`, `gtk-theme`,
`icon-theme`, cursor, UI/document font `Noto Sans 10`, monospace font
`Noto Sans Mono 10`). GTK3 uses XSettings, while GTK4/libadwaita reads
the GSettings key; because Nixpkgs stores schemas under
`share/gsettings-schemas/<name>` rather than the system-path link tree,
`environment.sessionVariables.XDG_DATA_DIRS` must list the
`gsettings-desktop-schemas`, `gtk3`, and `gtk4` schema directories. Keep
`adw-gtk3`/`adw-xfwm4` theme names (`adw-gtk3-dark` for GTK,
`adw-gtk3-dark-small` for xfwm4) and plugin names in sync if bumping
packages.

## Zhaoxin kernel module installation

`pkgs/zhaoxin/kernel-module/default.nix` must install through kbuild's
`modules_install` (`installTargets` + `installFlags` + `kernelModuleMakeFlags`
with `INSTALL_MOD_PATH`). nixpkgs signs every installed module and emits a
per-module `.ko.cer`; `aggregateModules` concatenates those into `modules.cer`.
Hand-copying the `.ko` files into `$out` skips both, and a consuming system
fails with `cat: updates/zx.ko.cer: No such file or directory`
(NixOS/nixpkgs#575192). Keep `INSTALL_MOD_DIR=updates` so the out-of-tree
modules do not collide with in-tree ones.

## Zhaoxin 10-bit scanout

`pkgs/zhaoxin/kernel-module/0020-fix-drop-10bit-plane-formats.patch` removes
the 10-bit plane formats from `chx_plane_formats[]`. The vendor
`DrmFormat2CBiosFormat()` only maps `ARGB2101010`; the XRGB/XBGR/ABGR variants
fall through to `A8R8G8B8`, so GNOME/Mutter's `XRGB2101010` scanout buffer is
decoded as 8-bit and colors are corrupted. Do not re-add the 10-bit formats
without fixing the mapping and testing on KX-6000.

## Documentation boundary

Every change to outputs, required consumer inputs, module behavior/conventions,
package local-file notes, or the verification workflow must update this
`AGENTS.md` and/or `README.md` in the same commit. If consumers must update
their flake input or lockfile, call that out in the commit body.

## Commit style

Conventional Commits, matching the consuming repos: `type(scope): description`
with `- ` bullet points in the body.

## License

GPL-3.0-only.
