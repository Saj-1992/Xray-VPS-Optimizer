# Changelog

All notable changes to this project are documented in this file.
The format follows [Keep a Changelog](https://keepachangelog.com/en/1.1.0/) and
this project adheres to [Semantic Versioning](https://semver.org/).

## [2.18.0] — 2026-12-09

### Fixed

- **`perf_apply` (`iface: unbound variable`)**: replaced leftover `${iface}` references in `src/modules/perf.sh` with `${iface_label}` for multi-NIC runs under `set -u`.
- **Node `nofile` persistence & live enforcement**: `limits_apply` now persists `default-ulimits` (`1048576`) into `/etc/docker/daemon.json` and applies `prlimit` live; `priority_apply` and `priority_detect` now cover container PIDs and native node services (`marzban-node`, `marznode`, `pg-node`, `pasarguard`, `remnanode`, `openvpn`).

## [2.17.0] — 2026-12-05

Full 30-item expert panel engineering & reliability upgrade.

### Security & Fixes

- **Fixed `DOCKER-USER` flush conflict (`security_docker_ufw`)**: moved Docker+UFW guard rules into a dedicated `st-docker-guard` chain hooked after `st-isp-fwd` (preserving ISP blocking for containers), added IPv6 support, and persisted via `server-tools-docker-guard.service`.
- **Synced `security_ssh_port` with ISP blocker & fail2ban**: changing SSH port now refreshes `st-isp-in` during and after the dual-port transition and reloads `fail2ban`.
- **Node config backup (`node_backup`)**: enforces `umask 077` during archive creation so private keys are never briefly world-readable.
- **Optional control-port flood guard (`security_flood_guard`)**: per-IP `hashlimit` rate limiting on SSH/panel ports (explicitly excluding VPN data ports).

### Added & Improved

- **Native `nftables` backend**: `isp_fw.sh` and `vpn.sh` (`vpn_mss_clamp`, `mss_verify`) now support pure-`nftables` hosts (`inet server_tools_isp`, `inet server_tools_mss`) without requiring `iptables` or `ipset`.
- **Multi-interface support (`net_public_ifaces`)**: applies `tc qdisc`, `accept_ra`, `RPS/XPS`, and `DOCKER-USER` guard across all UP public/VLAN interfaces.
- **Kernel & Performance**: persisted `anti_flood` in `config` + `fleet.sh`, dual-path `nf_conntrack_buckets` + `hashsize` live resize, `zstd` preference over `lz4` in `zram`, NUMA-aware RPS/XPS masking (`_perf_numa_mask`), and adaptive `netdev_budget` (`1200/10000` on L/XL forwarding tiers).
- **VPN & Tunnel Ops**: extended `detect_stack` / `priority_detect` (`xray@*`, `sing-box@*`, `wg-quick@*`, `remnanode`), fixed `priority_boot` multi-container wait, per-tunnel (`wg*`/`tun*`/`tap*`/`gre*`) MTU alignment, `time_verify` (NTP clock offset check), `certs_check` (TLS expiry <7d), and `python3`/`jq` `daemon.json` `default-ulimits` merge.
- **Diagnostics & Innovation**: `st advise` (`doctor_advise` kernel counter correlation), `st diff FILE` (`config_diff`), Before → After Benchmark Card after optimize, `preflight_check`, multi-point `snapshot.tsv` history, `TcpExt` counters, `tools_port_audit`, `tools_cc_benchmark`, and `--json` for `st isp status` & `st setup status`.
- **Architecture & Testing**: split `tools.sh` into `diag.sh` (read-only) and `ops.sh` (mutating), added `ST_ROOT` (`ST_TEST_MODE=1`) rootless integration harness (`tests/integration.sh`), and expanded `tests/unit.sh` to 95+ checks.

## [2.16.0] — 2026-11-18

Network engineering & daily VPN ops toolkit expansion.

### Added

- **`bridge` / `iran-relay` workload profile** (`--profile bridge` or `--profile iran-relay`): enables IPv4/IPv6 forwarding with `rp_filter=0` and `nf_conntrack_tcp_be_liberal=1` for asymmetric Iran ↔ foreign relay/tunnel paths.
- **Anti-flood kernel hardening** (`--anti-flood`): enables `tcp_syncookies=1`, tightens `tcp_synack_retries=2` and `tcp_syn_retries=2`.
- **Route quality & Reality SNI diagnostics** (`tools_ping_matrix`, `tools_sni_check`, `tools_tcp_status`): measures ICMP jitter + TCP/443 handshake latency, validates Reality SNI domains (TLS 1.3, ALPN `h2`, `X25519`), and displays live `tc -s qdisc` drop/overlimit stats plus UDP buffer error counters.
- **Guided `iperf3` peer bandwidth test** (`tools_iperf3`): single-shot server/client bandwidth testing between Iran relay and foreign exit nodes.
- **NIC Ring Buffer tuner (`tools_nic_ring`)**, **XanMod / BBRv3 pre-flight compatibility check (`tools_xanmod_check`)**, and **Safe Disk Cleaner (`tools_disk_cleaner`)** in the Tools menu.
- **Safe SSH port switch (`security_ssh_port`)** and **Docker + UFW `DOCKER-USER` guard (`security_docker_ufw`)** in the Security menu.
- **`st isp allow CIDR` / `st isp unallow CIDR`**: persistent whitelist management from the CLI, plus `nftables` awareness when `iptables` is missing.
- **`st --status --json`**: machine-readable JSON output for `--status`.

## [2.15.0] — 2026-11-18

Hardening and housekeeping from a project review: verification where it was optional, locking, rollback that behaves, tests that cover the pure logic.

### Security

- **`st --update` refuses what it cannot verify.** The release must match the published SHA256SUMS; if the checksum file cannot be fetched, sha256sum is missing, or the release download fails (the raw-branch fallback has no checksum at all), nothing is replaced. `--allow-unverified` is the explicit way around it.
- **ISP lists are checksum-verified** on `st isp update`: the sync workflow now publishes `data/isp/SHA256SUMS`; a list that does not match is not used (the current one is kept).
- **The Ookla speed-test client is pinned** by SHA-256 per architecture and is not unpacked or run when it differs.
- **`st setup`**: Marzban node and MHSanaei 3x-ui join Pasarguard node and alireza0 x-ui; `--sha256 HEX` pins an installer to an exact hash. Only one x-ui-style panel is installed per host (both use /usr/local/x-ui).

### Added

- **Run lock.** Changes to settings, the ISP blocker, the optimize pipeline, rollbacks, self-update and installers take an exclusive lock (`/run/lock/server-tools.lock`, waits up to 120 s). Two `st` runs can no longer interleave writes to the config, the manifest or the ipsets. It covers the operation, not a whole menu session, so the boot unit never waits behind an open menu.
- **`st --config-export [FILE]` / `st --config-import FILE`**: carry the portable settings (profile, qdisc, DNS, ISP blocker...) from one server to the next. Import validates every line first and applies nothing by itself.
- **Doctor: "Running proxies: file limit"** reads `Max open files` from /proc of the running Xray/sing-box processes and containers — the limit they really have, not the one on disk.
- **`tests/unit.sh`** (81 checks: validators, `ver_ge`, JSON escaping, ports, the sysctl "never lower a kernel default" rule, manifest/rollback bookkeeping, ISP parsing, the live classifier, settings import, the lock). CI runs it, plus `--dry-run` and `--verify` (and checks that `--verify --json` is valid JSON) in the five distro containers. ShellCheck now also covers the unit tests and tools/merge-isp.sh.

### Fixed

- **A second `st --rollback` repeated the same run.** A rolled-back run is now marked in the manifest, so the next rollback goes on to the one before it. When the run being undone created the sysctl file, the live kernel values are put back from the pre-tuning snapshot (before, they settled back only at the next reboot).
- **`--verify --json` could produce invalid JSON** (hostname, profile, hints with quotes or backslashes); every string is now escaped.
- **Containers (LXC / OpenVZ / Docker-like):** sysctl keys that the guest may not change no longer show up as permanent drift.
- Docs: README no longer carries a stale version number (and a smoke check keeps it that way), install commands point at the checksum-verified `releases/latest` asset, ROADMAP no longer lists v2.0.0 as pending.

### Changed

- The ISP blocker's code is split by job: `isp.sh` (settings, status, menu, CLI), `isp_lists.sh` (address lists), `isp_fw.sh` (ipsets, chains, boot unit, apply/verify). Functions were moved verbatim.
- Not done on purpose: native nftables backend for the blocker, an automatic Docker+UFW fix, irqbalance/NIC ring tuning, multi-snapshot history, UI language switch — each needs its own design and a real-host test.

## [2.14.4] — 2026-11-16

### Fixed

- ShellCheck SC2178 in the new SSH-only scope check (a variable name that clashed with an array elsewhere); no behaviour change. CI is green again.

## [2.14.3] — 2026-11-16

### Added

- **`st isp scope all | PORTS`** sets what the blocked ISPs are kept away from from the command line (before, only the menu could).
- **Existing connections are ended when a block is applied.** The rules drop an ISP's packets at once, but a socket that was already open stayed ESTABLISHED for hours and kept showing in `st isp live`. Applying the block now ends them (`ss -K`), only when all ports are blocked, never on the SSH port or for exempt addresses, and reports how many addresses it cleared — or says plainly when the kernel cannot do it.

### Fixed

- **A scope that names only the SSH port blocked nothing.** The SSH port is always exempt, so "tcp+udp 22" meant every MCI connection stayed open (found on a server whose scope had been set to 22). Status now says so in red, the menu and `st isp scope` refuse such a scope, and the fix is `st isp scope all`.

## [2.14.2] — 2026-11-16

### Fixed

- **After `st --update` (or `st --install` over an older version) the ISP blocker showed "rules are NOT fully in effect"** until it was applied again: the new version brings newer address lists, but the sets in the kernel still held the old ones. The blocker is now reloaded with the new lists as part of the update, and the result is reported ("ISP blocker reloaded with the new address lists").

## [2.14.1] — 2026-11-16

### Fixed

- **Security → Iran ISP blocker (menu) printed `ERROR unhandled failure` lines** on hosts where IPv6 is not enforced (2.13.0 and 2.14.0). The "packets dropped" counter listed the IPv6 chains, which do not exist there, and the failed listing counted as an error. A missing chain now simply counts as zero drops; `st isp status` and `st isp live` use the same code.

## [2.14.0] — 2026-11-16

### Added

- **`st isp live`** — how many connections each Iranian ISP has to this server right now: connections, distinct addresses, share bar, and for a blocked ISP whether anything is still connected. It reads the kernel socket table (`ss`) and the same address lists the blocker uses, so there is no capture and no extra service; ~0.8 s for 8,000 sockets. `--watch` refreshes every few seconds (`--interval N`, `q` quits) and shows the blocked-packet rate; `--port 443,8443` narrows it to some local ports. Also `l` in the ISP menu. The SSH port is left out unless you ask for it with `--port`.
- **Panels and nodes**: `st setup pg-node` installs a **Pasarguard node** and `st setup xui` installs the **x-ui panel (alireza0)**, each with the project's own official installer; `st setup status` shows what is installed. The installer is downloaded over HTTPS, must be a complete shell script (`bash -n`), is shown with its source URL and sha256, and (in the menu) needs a confirmation before it runs. Already-installed apps are not reinstalled; the project's own upkeep command is shown instead. In the menu: Tools → Panels, nodes & Docker (items 3 and 4). These installations are not undone by `st --rollback`.

### Fixed

- The Pasarguard installer URL used by the upstream project (`scripts/master/node.sh`) no longer exists; the current one is `scripts/main/pg-node.sh`.

## [2.13.0] — 2026-11-15

### Added

- **IPv6 for the ISP blocker.** MCI and Irancell publish IPv6 ranges (2a02:4540::/29 and 2a01:5ec0::/29 plus their announced prefixes); users coming over IPv6 used to bypass the block. They are now enforced with ip6tables and a second ipset whenever the host has IPv6 enabled, and torn down again when it is switched off. New data: `data/isp/<id>.ipv6`, refreshed by the weekly sync and by `st isp update`.
- **`st isp check IP`** (and `c` in the menu): which ISP list contains an address, whether that ISP is blocked, and whether the live rules drop it — or why not (exempt, or in no list, with a pointer to whois).
- Block/unblock safety:
  - the blocker's jump is kept as the **first** rule of INPUT and DOCKER-USER; before, an earlier ACCEPT rule (UFW, Docker, a saved ruleset) could let a blocked ISP through while everything looked fine;
  - verification now also checks that the chain really DROPs on the set, that the set still equals the lists on disk (checksum and size recorded at load) and the Docker hook;
  - a saved firewall file (rules.v4 etc.) that contains our rules is reported, because it is restored at boot before the ipsets exist and can make the whole restore fail;
  - teardown removes every duplicate hook, for both address families.

### Fixed

- **Mobinnet and TCI customers were blocked as MCI/Irancell.** The ranges added in 2.12.4 from the RIPE database included space that BGP shows announced by Mobinnet (AS50810: 178.131.0.0/18, 178.131.64.0/19, 178.131.96.0/20, 178.131.112.0/21, 178.131.128.0/18, 37.98.112.0/21, 188.211.0.0/20, 188.212.240.0/21, 188.213.192.0/22) and by TCI (AS58224: 185.115.76.0/23, 185.115.78.0/24). They are removed; block the respective ISP separately. Checked against 649 observed networks (300 MCI, 214 Irancell): all covered, none attributed to another ISP.
- Interactive messages that printed a stray line break in the middle of a format string.

## [2.12.4] — 2026-11-13

### Added

- **Complete MCI and Irancell (MTN) address space.** Cross-checked the RIPE database (all `inetnum` objects of the operators' organisations `ORG-MCCo2-RIPE` and `ORG-ICSa1-RIPE`) against the BGP-announced prefixes of their ASes (AS197207, AS44244) and added what the lists lacked, in `data/isp/extra/`:
  - **MCI**: 21 ranges (~78k addresses), e.g. `93.117.176.0/20`, `93.119.208.0/20`, `178.131.0.0/16` parts, `188.229.96.0/19` parts, `188.211.0.0/20`, `37.98.x`, `46.51.32.0/22`.
  - **Irancell**: `5.118.0.0/16`, `2.144.64.0/19`, `2.144.160.0/19`, `185.115.76.0/22` (~83k addresses). The old list had holes inside Irancell's 5.112.0.0/12 and 2.144.0.0/14 blocks.
- `asn.map` gains `mtn AS44244`, so Irancell's announced prefixes are refreshed weekly too (`data/isp/asn/mtn.ipv4`).

## [2.12.3] — 2026-11-12

### Added

- `data/isp/extra/<id>.ipv4`: hand-added ranges that survive every sync. First entry: `46.51.48.0/20` for MCI (it was also announced by AS197207; now it stays even if that changes).

## [2.12.2] — 2026-11-12

### Added

- **MCI list now includes every prefix announced by AS197207** (Mobile Communication Company of Iran), taken from BGP data via RIPEstat: 167 ranges the upstream list did not have. The mechanism is generic — `data/isp/asn.map` maps an ISP id to an AS number, `data/isp/asn/` holds its prefixes, `tools/merge-isp.sh` merges them with `data/isp/upstream/` into the embedded list, and the weekly sync refreshes both sources. Adding another AS for any ISP is one line.

### Fixed

- **Address lists were missing ranges.** The earlier normalisation de-duplicated on the network address and ignored the mask, so a range such as `x.y.0.0/17` disappeared whenever `x.y.0.0/20` was listed too — about 150 ranges of MCI and up to a fifth of the others. The lists are now exact (de-duplicated line by line); the weekly sync uses the same rule.

## [2.12.0] — 2026-11-01

### Added

- **`st repair` / Reboot check / "Survives reboot" in Doctor.** Verifies that every boot unit ServerTools created exists and is *enabled*, and repairs what is not (the ISP blocker's unit is recreated while anything is blocked). `st go` runs it automatically.
- **Boot units no longer depend on a manual `--install`.** Features whose unit calls `st` (ISP blocker, proxy priority) install the `st` command when it is missing, and the priority unit is re-enabled if it was ever disabled.
- **Rollback now reverts live state.** Undoing a run or restoring the original state first removes the ISP blocker chains/sets, MSS and NOTRACK rules and puts proxy priorities back, then restores files. The first sysctl apply on a host records the original kernel values and qdisc, and *Restore original state* sets them back.
- `st go` prints the health score before and after.

## [2.11.1] — 2026-11-01

### Fixed

- ShellCheck note in build.sh; stricter list check in the smoke test.

## [2.11.0] — 2026-11-01

### Changed

- **Iran ISP blocker rebuilt around toggles.** One screen lists every ISP as BLOCKED or open; type numbers to flip them (`1 3 5`), `a` blocks all, `n` opens all, `p` sets the ports, `w` the exempt IPs, `u` updates the lists. Run it as often as you like: it holds a *set* of blocked ISPs, every change re-applies the whole set, so blocking several and opening some again always ends in the state shown. Each change reports what was blocked/opened.
- **The address lists now live in this repository** (`data/isp`, with the upstream notice and license) and are **embedded in the built script** — the blocker needs no network and no other repository. `st isp update` refreshes them from here, and a weekly workflow (`sync-isp.yml`) pulls upstream changes, validates them and rebuilds.
- New CLI: `st isp status | block mci,mtn | unblock mtn | set LIST | all | none | reset | update`.
- The "allow only these ISPs" mode was retired (block the ones you want kept out instead); an old setting using it is switched off with a warning rather than misread.

## [2.10.1] — 2026-10-29

### Fixed

- Formatting (shfmt) in the ISP blocker.

## [2.10.0] — 2026-10-29

### Added

- **Iran ISP blocker** (Security → 5): block the address ranges of chosen Iranian ISPs (MCI, MTN, TCI, Rightel, Shatel, AsiaTech, Pishgaman, MobinNet, ParsOnline) on chosen ports or on all ports, or the reverse — let ONLY those ISPs reach given ports. Idea and ISP lists from [Kiya6955/IR-ISP-Blocker](https://github.com/Kiya6955/IR-ISP-Blocker); the lists are downloaded from there when used, validated line by line and cached.
  - one `ipset` hash:net set instead of thousands of iptables rules (constant-time lookup per packet);
  - also guards Docker-published ports through `DOCKER-USER` (matching the original destination port), which never pass through INPUT;
  - the SSH port and the IP of the session applying it are always exempt; extra IPs/CIDRs and always-open ports can be added;
  - persisted by a oneshot unit (`st isp-restore`) that restores from the cached lists at boot and exits — no daemon, no iptables-persistent;
  - Status shows the packets dropped; Update re-downloads the lists; Remove takes everything out; Doctor checks it.
  - IPv4 only (the published lists are IPv4).

## [2.9.1] — 2026-10-25

### Fixed

- **False "Kernel tuning" drift in Doctor, the health score and the menu.** `sysctl_verify` with no argument re-rendered the config from the current process's defaults (no profile, no tier, empty buffers), so on a perfectly tuned host every fresh `st --verify` or menu open reported drift and the score sat at 60%. It now compares the live kernel with the file ServerTools wrote, and reports "not configured" when there is none.

## [2.9.0] — 2026-10-25

### Changed

- **fq_codel is now always the first choice** of queue discipline, with BBR or without. `fq` and `cake` stay available through `--qdisc` / the `qdisc` config key; an unsupported choice falls back to fq_codel.
- Doctor gains an explicit **Queue discipline** check against what was configured, on both the kernel default and the real interface (multiqueue `mq` NICs handled).
- README refreshed for the new commands and features.

## [2.8.3] — 2026-10-25

### Fixed

- **Tuning silently overridden by /etc/sysctl.conf.** `sysctl --system` reads /etc/sysctl.conf last, so a stock line such as `net.core.default_qdisc=fq_codel` beat ServerTools on every apply and boot (Doctor showed permanent drift and the health score stuck at 60%). Conflicting lines (different value, keys we set) in /etc/sysctl.conf and later-sorting /etc/sysctl.d files are now commented out after being tracked, so a rollback restores them.

## [2.8.2] — 2026-10-25

### Fixed

- Health score no longer stuck at 60%: DNS and the firewall are decisions the user makes, so they are shown as optional and only count once enabled. "Fix everything" appears only when it can actually improve the score.

## [2.8.1] — 2026-10-25

### Fixed

- ShellCheck warning (SC1010) in the path-MTU probe.

## [2.8.0] — 2026-10-25

### Added

- **Proxy priority** (Tools → p, `st boost`, and a step in Quick/Auto/Go): native services (xray, x-ui, sing-box, hysteria) get a systemd drop-in with `Nice=-5`, `OOMScoreAdjust=-500`, `CPUWeight=200`, `LimitNOFILE=1048576`; Docker/Podman nodes (Marzban, pg-node, ...) are boosted live — every thread reniced, OOM shield, cpu-shares — with no restart, and re-applied at boot by a oneshot unit that exits immediately. `--no-priority` skips it.
- **Smart MTU / MSS**: measures the real path MTU with DF pings, compares it with the interface MTU, and clamps MSS to what fits (`--set-mss`, IPv4 and IPv6) when the path is narrower; falls back to automatic clamping otherwise. WireGuard interfaces with an MTU too large for the path are reported with the value to set.
- **Remaining capacity** on the dashboard and Status & Health: connection-table, memory, CPU load and open-file usage with colored bars, plus a rough "room for N more users" estimate.

### Changed

- Re-running the MSS fix replaces the old rule (live, UFW before.rules and boot unit) instead of stacking another.

## [2.7.1] — 2026-10-25

### Fixed

- Formatting of two UFW safety messages (CI shfmt).

## [2.7.0] — 2026-10-25

### Added

- `st go` shows the health score before and after (e.g. 40% → 100%).
- UFW lock-out protection: the port of your current SSH session is always allowed, and ports serving clients right now (panel, nodes, WireGuard) are listed and can be opened automatically before UFW is enabled.
- Disabling SSH password login now requires typing KEY-OK, so it cannot be accepted by reflex.

### Release

- Tagged releases publish `server-tools.sh` with a SHA-256 checksum; `st --update` verifies it.

## [2.6.0] — 2026-10-25

### Added

- `st go` — one command: detect, optimize with safe defaults, no questions, then a health summary (accepts `--users`, `--qdisc`, `--dns`, `--profile`).
- Health score (0-100) with traffic lights on the dashboard and a new Status & Health screen with a one-key "Fix everything".
- Quick Optimize asks one question — how many users online at once — instead of tier jargon; the tier prompt is gone from Custom.
- Update notice on the dashboard (checked at most once a day, 2 s timeout, press `u` to update).

### Changed

- Main menu reduced to five entries: Optimize · Status & Health · Security · Tools · Rollback. Node & Docker and Settings moved into Tools.

## [2.5.0] — 2026-10-25

### Added

- `--qdisc fq|fq_codel|cake` (and a prompt in Custom Optimize) to choose the queue discipline paired with BBR. Falls back safely when the kernel lacks it.
- `accounting` profile for VPN accounting servers (forwarding + user-based capacity).

### Changed

- Fork maintained at Saj-1992/Xray-VPS-Optimizer; self-update now points there.

### Removed

- Iranian APT mirror, XanMod kernel installer, anti-abuse egress profile and the upstream node installers (node config backup stays).

## [2.4.4] — 2026-07-24

### Fixed

- **Loopback-only listeners are no longer treated as service ports.** With UDP
  detection gone (2.4.3), the reserved-port list still changed on every run, and
  the remaining source turned out to be TCP: Xray keeps internal plumbing on
  `127.0.0.1` with a port the kernel assigns afresh at every start
  (`127.0.0.1:39036` one run, `127.0.0.1:57035` after a restart), while every
  port that actually serves clients (`*:11000`, `*:43582`, `*:62050`, …) is
  bound to a wildcard or a real address and returns unchanged across a restart.
  Detection now keeps only listeners reachable from off the box, which makes the
  rendered value identical run after run. Reserving a random loopback port was
  meaningless anyway — nothing outside can reach it, and the app asked the
  kernel for "any free port" to begin with. The same reachability rule now
  applies to NOTRACK candidates, where exempting a loopback port bought nothing.

## [2.4.3] — 2026-07-24

### Fixed

- **Reserved service ports are now deterministic, ending the last drift.** The
  auto-detected set is rebuilt from the live system on every render, and it
  included generic UDP listeners — but a userspace proxy opens one UNCONN socket
  per UDP session, and a QUIC/Hysteria session outlives any affordable sampling
  window, so those ephemeral ports were indistinguishable from a service. Every
  run therefore produced a *different* list (`…21837,…,49859` one run,
  `…17456,…,48561` the next) and `--dry-run` reported one key changing forever;
  2.4.1's coverage comparison could not absorb it, because each side held ports
  the other lacked. Detection now uses only unambiguous evidence — **TCP LISTEN
  sockets**, **WireGuard's own listen port** (asked of `wg`), and the explicit
  `reserved_ports` config key — which makes the rendered value identical on
  every run. A UDP-only service on a fixed port is pinned with `reserved_ports`.
  The two-sample UDP probe (and its one-second `sleep`, paid on every render and
  every Doctor run) is gone with it.

## [2.4.2] — 2026-07-24

### Fixed

- **`--dry-run` no longer predicts `cubic` on a host that will get BBR.** Dry-run
  deliberately does not `modprobe tcp_bbr` (it must change nothing), so on a
  host where BBR is a module that is not loaded *yet*, the kernel's
  `tcp_available_congestion_control` still said "no bbr" and the plan promised
  `cubic` + `fq_codel` — while the real run loaded the module and applied
  `bbr` + `fq`. The preview now inspects the module without loading it (the same
  approach `qdisc_supported` already used under dry-run), so the plan matches
  the outcome. A host where BBR is genuinely unavailable still reports `cubic`.

## [2.4.1] — 2026-07-24

### Fixed

- **`tcp_rmem` no longer shrinks the kernel's own initial receive buffer.** The
  buffer triples were hardcoded, so on a modern kernel (whose default is
  `4096 131072 6291456`) the middle field — the buffer every NEW socket starts
  with — was pushed back down to the pre-4.20 `87380`. Both `tcp_rmem` and
  `tcp_wmem` are now per-field **ceilings**: each of the three values is applied
  only when it is higher than the running kernel's, so a small tier can no
  longer shrink a large kernel default either.
- **Space-separated data was silently never split (six features affected).** The
  tool runs with a hardened global `IFS=$'\n\t'` — no space — which quietly
  broke every `for x in ${list//,/ }` and every `"${array[*]}"` join:
  - **NOTRACK never worked at all.** `iptables` received the whole rule as ONE
    argument (`[PREROUTING -p tcp --dport 62050]`) and the target as another
    (`[-j CT --notrack]`), so every rule was rejected; a multi-port entry was
    also sanitised down to nothing ("No valid ports given").
  - **MSS clamping never survived a reboot.** Its generated `ExecStart=` was
    joined with newlines and written across nine lines, leaving an unloadable
    systemd unit.
  - **Reserved-port checks were inert**, then wrong: the port expander returned
    empty for any list, so Doctor reported every port of a multi-port reserved
    list as unreserved.
  - **Node-API restriction did nothing** for the default `62050,62051` — the
    pair arrived as a single invalid "port" and was skipped.
  - The SSH-hardening summary printed one line per setting.
  Added two supported helpers (`ports_split`, `join_sp`) and routed every such
  site through them.
- **The reserved-ports key no longer drifts forever.** It is the one key whose
  intent is rebuilt from the live system on each render, so its set legitimately
  changes between runs and an equality test could never hold. It is now compared
  by **coverage** — reserving more than we ask for is harmless, a missing port
  is the real hazard, and Doctor still reports that separately.
- **Transient proxy sockets are no longer reserved as service ports.** A
  userspace proxy opens one unconnected UDP socket per session, and a
  QUIC/Hysteria session outlives the two-sample probe, so 64 ephemeral ports
  (the whole cap) were being reserved on a busy node. An implausible number of
  UDP candidates is now recognised as session churn and dropped, with a warning
  pointing at the `reserved_ports` config key for real UDP services.

## [2.4.0] — 2026-07-24

### Added

- **Full IPv6 disable (Tools → Network → IPv6 control).** IPv6 can cause
  connection races, DNS/route leaks or lag on some VPN setups. This switches the
  whole IPv6 stack off on every interface via a tracked sysctl drop-in
  (`disable_ipv6` on `all`/`default`/`lo`) — no reboot, no GRUB edit — and one
  Enable (or a normal rollback) puts it back. It is opt-in only, never part of
  Quick Optimize, and refuses to run on a host that reaches the network only
  over IPv6; it also warns when the current SSH session is over IPv6 or when a
  service listens on `[::]`. A matching `ipv6_verify` drift check joins Doctor.
- **Speedtest location picker.** Beyond the default nearest server you can now
  **choose a nearby server** from the live list or target **any city/country by
  its speedtest.net server ID**, so you can measure the route to a specific
  region — not just the closest one.

### Changed

- **Premium, unified speedtest UI.** Both back-ends (Ookla and the HTTP
  fallback) now render one consistent result card — Server · ISP · Ping (with
  jitter) · Download · Upload · Packet loss · Result URL — in the same style as
  the rest of the tool. The Ookla path reads its `jsonl` stream to animate a
  live latency/download/upload status line with a percentage, instead of a
  blank wait.

## [2.3.4] — 2026-07-24

### Changed

- **Reliable bandwidth test (Ookla-first).** The old option used the deprecated
  speedtest.net Python client (`speedtest-cli`), which breaks against Ookla's
  API and is filtered from Iran — it "worked once, then stopped." The plain
  Cloudflare-HTTP replacement then hit `HTTP 403` on `__down` from some
  server IPs (upload still worked, download read 0). The test now tries, in
  order: (1) an Ookla binary already installed; (2) the **official Ookla CLI**,
  fetched, run once and deleted — accurate, picks a nearby server, and immune
  to Cloudflare 403s (zero persistent footprint, consent-based, like
  `bench.sh`); (3) a self-contained HTTP test of **download + upload + latency**
  with four parallel streams, a browser User-Agent (to dodge the 403), and
  download mirror fallback (Cloudflare → Hetzner → …).
- **Richer benchmark.** The disk test now averages **three 1 GB runs** (so a
  single cached run can't flatter it), and the report adds the CPU model and
  **AES-NI** status — which decides TLS/Reality throughput on a proxy node.

### Fixed

- **DNS now sticks on netplan/DHCP hosts.** On a systemd-networkd link the
  DHCP-provided servers OUTRANK the global resolved config, and a runtime
  `resolvectl dns` override was clobbered by networkd re-pushing the DHCP DNS
  after the resolved restart — so a chosen provider silently never took effect
  (the WARN some users saw). The link is now fixed first: a networkd drop-in
  pins our servers and sets `UseDNS=false`, applied with a blip-free
  `networkctl reload` *before* resolved restarts, then re-asserted at runtime
  afterwards. Persist → restart → re-assert, in that order.
- **Capacity sysctls no longer regress a modern kernel.** `vm.max_map_count`,
  `fs.file-max`, `fs.nr_open` and `net.core.optmem_max` were fixed values that
  on kernel 6.x are *lower* than the running defaults (e.g. `max_map_count` is
  1048576 since 6.7, `file-max` is effectively unlimited) — so the tool was
  quietly lowering them. They are now **ceilings**: applied only when higher
  than the live value, never below it.
- **`net.ipv4.udp_mem` is no longer set.** The fixed RAM formula produced values
  *below* the kernel's own RAM-scaled default, capping UDP memory on busy
  QUIC/Hysteria nodes. The kernel already sizes this well; we leave it alone.
- **No more false `accept_ra` drift on static-IPv6 links.** Per-interface
  `accept_ra=2` is now pinned only where the link actually accepts RAs; on a
  statically-addressed link networkd holds it at 0 and reverted us on every
  reload, showing as a permanent one-key drift in `--verify` / `--dry-run`.

## [2.3.1] — 2026-07-24

### Changed

- **Calmer, cleaner UI.** The 2.3.0 redesign was too busy — a full-width
  separator bar under every menu group and a horizontal rule between every
  status section made the screens feel boxed-in. Rewrote the layout to lean on
  whitespace instead of lines:
  - Menu groups are now lightweight coloured labels (no separator bars), with
    blank-line spacing; the main menu is four calm groups (Optimize · Inspect ·
    Manage · System).
  - Menu rows are aligned and quieter: `1  Quick Optimize   hint` — no
    brackets, arrows, or em-dashes.
  - The **dashboard** is four compact lines (Host · Machine · Network ·
    Workload) instead of two boxed sections.
  - **System Status** drops the eight inter-section rules; sections are set off
    by a `▍` accent bar and whitespace, so the whole report reads in one calm
    pass.
  - The long **Network & VPN Tools** menu is grouped (Diagnose · Measure ·
    Network · System), and all submenus share one quiet input caret.

## [2.3.0] — 2026-07-24

Inspired by a comparison with `jestivald/node-accelerator`: adopted its best
data-path ideas within our zero-footprint rules, made Quick Optimize more
complete, and reworked the UI.

### Added

- **CPU/NIC performance step (`perf.sh`), on by default in Quick Optimize.**
  Three `/sys`-level wins that sysctl cannot express, all applied live and
  persisted through a single zero-footprint oneshot unit:
  - **RPS/RFS/XPS** — spreads NIC softirq processing across every core.
    Decisive on the single-queue virtio NICs most VPS ship, where one core
    otherwise caps the whole node's packet rate. **Enabled only when the NIC
    has fewer hardware queues than cores** (a multi-queue NIC already spreads
    via RSS); override with the `rps_mode` config key (`auto`/`on`/`off`).
  - **CPU governor = performance** — removes clock ramp-up latency on bursty
    proxy traffic; silently skipped where `cpufreq` is absent (typical VPS).
  - **Transparent Huge Pages = madvise** — stops khugepaged compaction stalls
    from adding tail-latency spikes, without denying THP to code that asks.
  Every write is non-disruptive (takes effect without resetting the link), so
  it is safe on a node already carrying users. `perf_verify` joins Doctor;
  `--no-perf` skips it in `--auto`.
- **New high-value base sysctls** (all Layer 1, universally safe): `fs.nr_open`
  (raising nofile is silently capped without it), `vm.max_map_count = 262144`
  (Xray/sing-box map many buffers per connection), `net.core.netdev_budget`
  with `netdev_budget_usecs` (single-core PPS ceiling), `tcp_min_snd_mss = 512`
  (CVE-2019-11479 floor), and ICMP broadcast/bogus-error hardening.

### Changed

- **UI redesign.** Grouped main menu (Optimize / Inspect / Recover / Secure /
  Tools / Maintain), an at-a-glance optimized/not-optimized status badge on the
  dashboard, sleeker `▸` section headings and `❯ [n] Label — hint` menu rows,
  a beginner hint line, and a new `ui_badge`/`ui_menu_group`/`ui_hint` toolkit.
  All glyphs degrade to ASCII on non-UTF-8/`NO_COLOR`/dumb terminals.
- New `log_note` helper for informational, step-buffered asides.

### Fixed

- **The ERR trap fired on the deliberate final `return`.** `main` returns
  `ST_EXIT_CODE`, which is 1 (a step failed) or 3 (warning/drift) by design —
  but the ERR trap was never cleared, so *every* run that ended in a warning
  printed a spurious `unhandled failure (exit=3) … return "$ST_EXIT_CODE"` to
  stderr and logged it as ERROR. The trap is now cleared right before the
  report-and-return tail. (Present since the exit-code contract was added.)
- **The perf step could abort Quick Optimize on a read-only `/sys`.**
  `_perf_plan` ended on a `for`/guard whose false result leaked into the bare
  `plan="$(_perf_plan …)"` capture — the same class the 2.2.0 notes described.
  On unprivileged-LXC VPS (read-only `/sys`) every writability test is false,
  so the helper returned non-zero and, with perf now default in Quick
  Optimize, took the whole run down. It now returns success explicitly and the
  empty plan simply skips the step.
- **The perf step reported OK when `systemctl daemon-reload` failed.** A failed
  reload now escalates the step to WARN instead of hiding behind a note
  (golden rule 4).
- **NOTRACK could break Docker/DNAT-forwarded ports.** A NOTRACK'd port skips
  the `nat` table, so exempting a Docker-published (`-p`) port silently broke
  its forwarding — fatally with `userland-proxy: false`. DNAT/REDIRECT target
  ports are now read from the live `nat` table, excluded from the suggestion,
  and hard-dropped even if entered manually.
- **Port set math used `comm` on numerically-sorted input.** `comm` needs
  *byte*-sorted input, but ports are sorted numerically, so lists mixing
  different digit-lengths (e.g. `8443` vs `51820`) produced wrong results and
  "not in sorted order" noise. Replaced with collation-safe `_ports_intersect`
  / `_ports_subtract` awk helpers — fixes NOTRACK candidate selection and the
  reserved-ports UDP intersection introduced in 2.1.2.
- **`marznode` was not detected.** Gozargah renamed marzban-node to `marznode`;
  detection and the post-optimize restart prompt now match both.

### Comparison notes (deliberately NOT adopted)

- `ethtool -G` ring/coalesce tuning — can reset the link and harms latency on
  many hypervisors (already excluded in `docs/SYSCTL.md`); kept out so the perf
  step stays safe to run on a live node.
- CrowdSec, fleet auto-sync, blocklist auto-refresh — all require a resident
  agent or timer, which violates the zero-footprint rule. The NOTRACK feature
  (2.2.0) and per-IP anti-abuse already cover the node-side conntrack/abuse
  surface without a daemon.

## [2.2.0] — 2026-07-24

### Added

- **NOTRACK — exempt proxy data ports from connection tracking.** New
  Network-tools action (option `n`) for userspace-proxy nodes (Xray/Reality,
  VLESS/VMess/Trojan, Hysteria). Such a proxy terminates every inbound
  connection in userspace and opens its own outbound sockets, so the conntrack
  entry the kernel creates for each of the millions of short-lived client
  connections is pure overhead. Exempting the proxy ports (raw table, both
  directions, IPv4+IPv6) keeps the conntrack table near-empty — it can no
  longer hit `nf_conntrack_max` under load — and removes the per-packet
  tracking cost on the hottest path on the box. SSH and detected WireGuard
  ports are excluded automatically because they genuinely need conntrack; the
  target form is probed per kernel (`-j CT --notrack`, else legacy
  `-j NOTRACK`). Persistence is a zero-footprint oneshot systemd unit that
  re-adds the rules at boot and removes them on rollback; `notrack_verify`
  joins the Doctor drift checks.

### Fixed

- **`--dry-run` crashed on a host with no default route.** `_sysctl_render`
  ended on `[[ -n $iface ]] && printf …`; with no default interface that
  guard is false, so the function returned non-zero, and the bare
  `rendered="$(_sysctl_render)"` propagated it into the ERR trap under
  `errexit`. Value-producing helpers now return success explicitly.
- **The ERR trap fired on incidental non-zero returns.** Same root cause as
  above generalised: a helper whose stdout is captured must not leak the exit
  status of a trailing conditional. Documented the contract and hardened the
  one helper that violated it.
- **"Effect since baseline" was broken on every host.** The global
  `IFS=$'\n\t'` has no space, so the space-separated `awk` output of the TCP
  counters landed entirely in the first variable, and the delta arithmetic in
  `snapshot_report` then operated on `"a b c"`. The counter read now forces a
  space `IFS`.
- **The default interface could be silently blanked.** `net_default_iface`
  and `net_default_gw` piped `ip route` into an early-exiting `awk`; the
  SIGPIPE'd `ip` made the pipeline return 141 under `pipefail`, and the
  callers' `|| x=''` guards then discarded a correct answer. Both capture the
  route first and parse it from a here-string (same fix as the 2.1.1 batch),
  which also removes the crash path above on hosts that *do* have a route.

## [2.1.2] — 2026-07-23

### Fixed

- **Reserved service ports were mostly wrong.** `sub()` turns an awk field
  into a string, so `$5 >= 10240` compared text — `"22"` ranks above
  `"10240"` — and ports such as 22, 53, 443 and 1080 ended up in
  `ip_local_reserved_ports` while genuine high ports (a node API on 62050)
  were pushed out by the 64-entry cap. The comparison is numeric now.
- **Transient proxy sockets are no longer reserved.** A node's short-lived
  outbound UDP sockets show up in `ss -uln` exactly like real servers, so
  the list churned every second and Doctor reported drift constantly. TCP
  listeners are taken as-is; UDP is sampled twice a second apart and only
  the intersection (WireGuard, Hysteria, …) is kept. Apply and Doctor share
  the same source, so their expectations always match.
- `--dry-run` printed a stray `->` line when nothing had drifted (iterating
  `"${arr[@]-}"` over an empty array yields one empty element); the summary
  counter had the same pattern.

## [2.1.1] — 2026-07-23

### Fixed

- **Values read through a pipe could be silently discarded.** With
  `pipefail`, an `awk`/`sed` that exits on the first match kills the
  producer with SIGPIPE, the pipeline returns 141, and the caller's error
  branch then throws away a value that was read perfectly well. This showed
  up as `DNS over TLS: n/a` in the status report, and was latent in
  `detect_ssh_port` — where losing a custom SSH port would have opened the
  wrong port in UFW. Everything affected now captures the command output
  first and parses it from a here-string
  (`dns_over_tls_state`, `_dns_global_servers`, `_dns_probe_ms`,
  `detect_ssh_port`, `_dns_persist_link`, `_abuse_local_subnet`, UFW and
  qdisc status in the report).
- **False "1 key did not take the expected value" warning.** The verify pass
  re-rendered the configuration instead of checking the text that was
  written, so live inputs (listening ports, swap backend) could differ
  between the two renders; and the kernel normalises
  `ip_local_reserved_ports` into merged ranges, which never matched the
  written string. The rendered text is now produced once and reused, and
  that key is compared as a port set.
- The interface-specific `accept_ra` line is written with systemd's `-`
  prefix so an early-boot apply cannot log an error when the NIC is not up
  yet.
- Warnings raised inside a step no longer break the status line: they are
  buffered and printed underneath the step's verdict.
- Failing sysctl keys are now named in the warning itself instead of only
  in the log.

## [2.1.0] — 2026-07-23

### Fixed — critical

- **IPv6 died after a reboot on RA/SLAAC providers.** Enabling
  `ipv6.conf.all.forwarding` makes the kernel ignore router advertisements,
  which removes the IPv6 default route on the next boot. `accept_ra = 2` is
  now written for `all`, `default` and — because the setting is per-device —
  the live default interface by name.
- **SSH hardening could silently not apply.** sshd honours the FIRST value
  it reads and processes `sshd_config.d` in lexical order, so the old
  `99-server-tools.conf` lost against `50-cloud-init.conf`. The drop-in is
  now `00-server-tools.conf`, the superseded file is removed, and every
  setting is verified against `sshd -T` instead of being assumed.

### Fixed — high

- `--auto` always exited 0. There is now a documented exit-code contract
  (0 success, 1 failure, 2 usage error, 3 warnings/drift) that propagates
  from every step, which makes the tool usable in Ansible and CI.
- UDP conntrack timeouts are tuned for QUIC/Hysteria2 nodes
  (`udp_timeout`, `udp_timeout_stream`, plus TCP time-wait/close-wait and
  generic timeouts); WireGuard keeps longer-lived mappings on purpose.
- Reserved service ports are no longer capped at 32 individual entries:
  consecutive ports collapse into ranges, the cap is 64 entries, extra
  ports can be pinned with the `reserved_ports` config key, and `--verify`
  reports listeners that appeared later.
- `vm.swappiness` follows the swap backend: 100 on zram (compressed RAM
  should be used), 10 on a disk swap file. The swap step therefore runs
  before the sysctl step.
- `--profile/--tier/--users/--dns` without `--auto`/`--dry-run` used to be
  ignored silently; they now exit 2 with an explanation.
- `tcp_fastopen` drops to client-only (1) on VPN profiles: server-side TFO
  adds a fingerprint and some middleboxes drop SYNs carrying data.

### Fixed — medium

- `FallbackDNS` is reset to empty instead of carrying a dead value — this
  also removes the distribution's Google/Cloudflare fallbacks, which could
  silently answer queries the chosen resolver refused.
- Per-link DNS overrides now cover every up link, not just the default
  route; the boot unit resolves interfaces at runtime and pulls in
  `network-online.target` with `Wants=`.
- MSS clamping survives `ufw reload` (persisted in `before.rules`, reverted
  automatically if UFW rejects the change).
- Old run backups are pruned (newest 10 kept); `original/` is never touched.
- `--install`/`--update` no longer record `/usr/local/bin/st` in the
  manifest, so a later rollback cannot delete the command itself.
- A missing `SHA256SUMS` during self-update is reported instead of silently
  skipping verification.
- `--dry-run` no longer runs `modprobe`; qdisc support is inspected with
  `modinfo` in that mode.
- IPv6 addresses are validated properly (groups, single `::`) instead of
  accepting anything containing a colon.
- Docker containers inherit limits from the engine: the tool now offers to
  write `default-ulimits` when `/etc/docker/daemon.json` does not exist and
  prints the exact snippet when it does.

### Added

- **`--verify` / Doctor menu** — drift detection across every module
  (`<module>_verify()` is now a formal contract), unreserved-port check,
  and measured effect since the baseline. `--json` makes it fleet-friendly.
- **Before/after snapshot** — TCP retransmits, interface drops and conntrack
  are captured before the first change so the effect can be measured later.
- **`--rollback-original`** — restore the state from before ServerTools ever
  ran, in one step (menu: Rollback → Restore original state).
- **Anti-abuse egress profile** — blocks outbound SMTP/worm ports and
  RFC1918/CGNAT ranges while keeping the provider's own subnet reachable,
  and switches SSH to a rate-limited rule.
- **Node API restriction** — 62050/62051 limited to the panel IP.
- **Node & Docker menu** — configuration backup (certificates included),
  official upstream installers shown in full before running, Docker ulimits.
- **Network tools** — bandwidth test (speedtest client or dependency-free
  HTTP download), quick CPU/disk benchmark, live view of
  conntrack/sockets/traffic, and APT mirror switching for Iran-hosted
  servers with automatic rollback when `apt-get update` fails.
- **Real qdisc probing** — support is tested by attaching the qdisc to
  loopback instead of being assumed; `cake` and any other qdisc can be
  selected with the `qdisc` config key.

## [2.0.1] — 2026-07-23

### Fixed

- **DNS was reported as applied while the old servers stayed in effect.**
  Two root causes, both fixed: systemd *appends* to list settings in
  drop-ins, so the previously configured servers stayed ahead of ours (the
  drop-in now resets `DNS=`/`FallbackDNS=` before assigning them), and
  per-link DNS from netplan/DHCP takes precedence over the global
  configuration, so it is now overridden at runtime and persisted — by
  clearing the link's DNS in a systemd-networkd drop-in where the link is
  networkd-managed, otherwise through a oneshot unit.
- DNS application is verified against the servers that will really answer
  queries (link scope, then global, then resolv.conf) instead of only
  checking that the resolved stub is in place; a mismatch now reports WARN.
- `/etc/resolv.conf` that bypasses systemd-resolved is detected and gets the
  servers written into it directly as well.
- Tracking the same file twice in one run overwrote its run backup with the
  already-modified content, which would have made rollback restore our own
  file instead of the original.
- The post-limits restart offer missed containers whose name does not carry
  the product (a pg-node container is often just `node`); it now matches on
  name and image, covers podman, and warns that a restart disconnects users.
- The same restart offer asked nothing at all even when it found containers:
  the loop fed the container list on stdin, so the `read` inside the
  confirmation consumed it instead of the user's answer — and bash suppresses
  a prompt entirely when stdin is not a terminal. The list is now read
  through a dedicated file descriptor.

### Added

- System Status is now a full report: hostname/arch/timezone and NTP sync,
  swap backend (zram vs file), interface MTU and active qdisc, TCP socket
  counts, a dedicated DNS section (resolver stack, servers in effect, DoT
  state, resolv.conf mode), accept-queue and buffer values, conntrack usage
  with percentage, nofile limits (shell, systemd, docker advisory),
  firewall/fail2ban/SSH state, and the applied profile/tier/user count.
- `Electro` and `Begzar` are now selectable with `--dns` too.
- Support reports (`--report`) include the DNS section and nofile limits.
- The DNS menu shows the servers currently in effect, and after applying,
  the optimizer prints the servers that actually answer queries.

## [2.0.0] — 2026-07-19

First stable release of the full rewrite ("ServerTools v2").

### Added — hardening & pro-features round

- User-based capacity model: `--users N` (or the `expected_users` config
  key, asked in Custom Optimize) sizes conntrack from the real user count
  instead of RAM, bounds `tcp_mem` explicitly, and prints an honest
  RAM-feasibility warning with numbers (docs/PROFILES.md).
- Persian documentation: full step-by-step usage guide `docs/GUIDE.md`
  (RTL layout with LTR command blocks); README reworked to proper RTL.

- `--dry-run`: renders the exact sysctl file for the resolved profile/tier
  and diffs every key against the live kernel — applies nothing.
- `--report` / Tools menu: plain-text support report (system, workload,
  live tuning keys, swap, manifest tail, log tail), printed and saved.
- Reserved service ports: listening ports inside the ephemeral range are
  auto-added to `net.ipv4.ip_local_reserved_ports` so outgoing connections
  can never collide with panel/node listeners.
- zram swap backend (`swap_backend = auto|file|zram`): swap file remains the
  default; auto falls back to compressed-RAM zram when the disk is too
  small. Boot persistence via oneshot unit; rollback swapoffs and resets.
- Service-restart offer after limits changes (running services keep the old
  nofile until restarted); batch mode prints the affected containers.
- XanMod kernel installer (BBRv3) as an ADVANCED consent-based tool:
  apt-only, CPU psABI level detection, double warning, container-virt guard.
- DNS: Electro and Begzar presets (public-IP Iranian resolvers); latency
  test now measures real DNS queries via dig (ping fallback);
  `DNSOverTLS=opportunistic` on systemd-resolved; resolv.conf gains
  `options timeout:2 attempts:2 rotate`; stub-bypass detection warns when
  apps would not see the new DNS.
- sysctl base: `tcp_rfc1337=1`, `optmem_max`, L/XL high-churn caps
  (`tcp_max_tw_buckets`, `tcp_max_orphans`) — doc and code now in sync;
  live qdisc switch via `tc qdisc replace` (no reboot needed).
- Detection: Hiddify, sing-box, Hysteria, OpenVPN, and podman containers.

### Fixed

- Rollback now disables systemd units it created (manifest `unit` action) —
  no more dangling `.wants` symlinks after removing MSS/zram units.
- `ss | head` under pipefail produced spurious warnings on long listings.
- Self-update downloaded the release twice; now a single verified download.
- Public-IP lookup trimmed (2 endpoints, 2s timeout) so the first dashboard
  render never feels stuck on broken-connectivity servers.

### Added — Phase 4 (automation & distribution)

- `--auto` non-interactive mode for fleet provisioning: applies the base
  layer plus the detected (or `--profile`-forced) workload profile without
  any prompt. Companions: `--tier S|M|L|XL`, `--dns <provider|ip1,ip2>`
  (DNS untouched when omitted), `--no-swap`, `--no-limits`, `--no-extras`.
  Example: `st --auto --profile vpn-node --tier L --dns cloudflare`.
- `--install`: installs the running script as `/usr/local/bin/st` (tracked
  in the manifest); works from a file or from a `bash <(curl ...)` pipe.
- `--update`: self-update preferring the latest GitHub Release with SHA-256
  verification, falling back to the raw main build until the first release
  exists; every download must pass `bash -n` and a fingerprint check before
  anything is replaced. Both also available in the Settings menu.

### Added — Phase 3 (security, VPN-aware tuning, network tools)

- `security` module (all consent-based): UFW setup with SSH-port auto-detect
  and lockout protection (allow rule lands before any deny), extra-port
  validation, and a Docker-bypass warning; fail2ban sshd jail (systemd
  backend, resident cost stated up front); SSH hardening via a
  `sshd_config.d` drop-in validated with `sshd -t` before restart —
  key-only login is offered only when an authorized_keys file exists.
- `vpn` module: MSS clamping (IPv4+IPv6) with boot persistence through a
  systemd **oneshot** unit (runs once, exits — zero-footprint compliant);
  Docker+UFW bypass audit listing the currently published ports.
- `tools` module: ping matrix against Iran + global targets (latency/loss),
  DNS provider latency test, live TCP/conntrack status (BBR, forwarding,
  table usage %), listening-ports snapshot.
- `pkg_install` helper (apt/dnf/yum/pacman, single index refresh, log-routed
  output) — packages are only ever installed after explicit consent.
- Main menu gained Security and Network & VPN tools sections.
- `ROADMAP.md`: phases, backlog, and v2.0.0 release criteria moved out of
  CLAUDE.md.

### Added — Phase 2 (optimization modules)

- Layered profiles (`general`, `vpn-node`, `wireguard`, `panel`, `full`) with
  auto-detection and manual override; capacity tiers S/M/L/XL sized by RAM,
  with the estimated kernel RAM cost of the conntrack table shown up front.
- `sysctl` module implementing `docs/SYSCTL.md`: BBR/fq detection with
  persistence, tier-scaled backlogs/buffers, UDP memory for QUIC/Hysteria2,
  and for VPN profiles: IPv4+IPv6 forwarding, conntrack sizing with hash
  buckets (modprobe.d persisted), 1-hour established timeout, rp_filter=2 and
  ICMP-redirect hardening. Applied keys are verified and reported honestly.
- `dns` module: provider presets (Cloudflare/Google/Quad9/OpenDNS/Shecan),
  custom IPv4/IPv6 entries, per-provider latency test, systemd-resolved
  drop-in or tracked resolv.conf. "Keep current" now really keeps it
  (legacy bug: it silently applied the default provider).
- `swap` module: fstab entry written only after `swapon` verifiably succeeds;
  explicit btrfs CoW handling; disk headroom check.
- `limits` module: nofile 1048576 via PAM + a systemd drop-in (no more
  sed-editing `system.conf`).
- `extras` module: journald disk cap (100M) and NTP enablement.
- Quick Optimize (plan → confirm → per-step OK/SKIP/WARN/FAIL → summary) and
  Custom Optimize (profile, tier override, per-module toggles).
- Rollback now swapoffs an active swap file before removal and reloads
  sysctl when tuning files were restored.

### Added — Phase 1 (skeleton and core runtime)

- Modular `src/` tree compiled into a single `dist/server-tools.sh` by `build.sh`.
- Core runtime: strict mode with a global `ERR` trap, leveled logging with
  rotation, terminal capability detection (color / UTF-8 / NO_COLOR),
  reusable UI kit (boxes, key/value rows, menus, confirm/pause).
- Persistent state: config file at `/etc/server-tools/config`, change manifest
  at `/var/lib/server-tools/manifest.tsv`.
- Backup engine: pristine `original/` copy on first touch (never overwritten),
  per-run backups, manifest-driven rollback (`--rollback` and menu).
- Workload detection: Marzban panel/node, Pasarguard node (pg-node), x-ui,
  WireGuard, wg-dashboard.
- System status report (`--status` and menu) with cached public IP lookups.
- CLI entrypoint: `--status`, `--rollback`, `--version`, `--help`,
  `--no-color`, `--debug`.
- CI: ShellCheck + shfmt lint, build, smoke tests across Ubuntu 20.04/22.04/24.04
  and Debian 11/12 containers. Release workflow publishing the built script with
  SHA-256 checksums on tags.
- Documentation: `docs/ARCHITECTURE.md`, `docs/PROFILES.md`, `docs/SYSCTL.md`
  (tuning spec), `docs/ROLLBACK.md`, `docs/FAQ.md`, `CLAUDE.md`.

### Changed

- Legacy scripts (`opt.sh` V15.2.0, `opt-gcore.sh` V11) moved to `legacy/` and
  frozen. Their old raw-URL install paths changed accordingly.

### Planned

Future ideas and release criteria live in `ROADMAP.md`.
