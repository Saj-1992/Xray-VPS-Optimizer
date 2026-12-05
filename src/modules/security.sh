# shellcheck shell=bash
# ============================================================================
# modules/security.sh — Layer 3 optional hardening: UFW, fail2ban, SSH.
#
# Everything here is consent-based (CLAUDE.md rule 1). fail2ban is the only
# resident service in the whole project and its cost is stated before the
# user agrees. The SSH allow rule always lands before any deny rule, and the
# sshd drop-in is validated with `sshd -t` before restart — no lockouts.
# ============================================================================

readonly ST_F2B_JAIL='/etc/fail2ban/jail.d/99-server-tools.local'
# sshd applies the FIRST value it sees for a keyword and reads the drop-in
# directory in lexical order, so a 99- file loses against the cloud-init
# 50-cloud-init.conf that ships with most images. 00- wins.
readonly ST_SSHD_DROPIN='/etc/ssh/sshd_config.d/00-server-tools.conf'
readonly ST_SSHD_DROPIN_LEGACY='/etc/ssh/sshd_config.d/99-server-tools.conf'

# detect_ssh_port — the port sshd really listens on. `sshd -T` is the only
# source that accounts for drop-ins; the config file and `ss` are fallbacks.
# Nothing is parsed through a pipe: an early-exiting awk would SIGPIPE the
# producer and pipefail would then discard a perfectly good answer — and
# guessing 22 here could lock the user out through the firewall rules.
detect_ssh_port() {
  local port='' out=''
  if has_cmd sshd; then
    out="$(sshd -T 2>/dev/null)" || out=''
    [[ -n $out ]] && port="$(awk '$1 == "port" {print $2; exit}' <<<"$out")"
  fi
  if [[ -z $port ]]; then
    port="$(awk '/^[[:space:]]*[Pp]ort[[:space:]]/ {print $2; exit}' /etc/ssh/sshd_config 2>/dev/null)" || port=''
  fi
  if [[ -z $port ]] && has_cmd ss; then
    out="$(ss -tnlp 2>/dev/null)" || out=''
    [[ -n $out ]] && port="$(awk '/sshd/ {sub(/.*:/, "", $4); print $4; exit}' <<<"$out")"
  fi
  [[ $port =~ ^[0-9]+$ ]] || port=22
  printf '%s' "$port"
}

# _ssh_session_port — the server-side port of the SSH session running this
# tool (from SSH_CONNECTION), empty when not run over SSH. It can differ from
# the configured port (NAT, port forwarding), and blocking it drops the user.
_ssh_session_port() {
  local port
  port="$(awk '{print $4}' <<<"${SSH_CONNECTION:-}")"
  [[ $port =~ ^[0-9]+$ ]] && printf '%s' "$port"
  return 0
}

security_ufw() {
  ui_section "UFW firewall"
  if ! has_cmd ufw; then
    ui_confirm "UFW is not installed. Install it now?" || return 0
    if ! pkg_install ufw; then
      log_error "UFW installation failed — see the log."
      return 0
    fi
  fi

  local ssh_port
  ssh_port="$(detect_ssh_port)"
  printf 'Detected SSH port: %s — it is allowed FIRST, so you cannot be locked out.\n' "$ssh_port"
  if ! ufw allow "${ssh_port}/tcp" >/dev/null 2>>"$ST_LOG_FILE"; then
    log_error "Could not add the SSH allow rule — aborting before any deny rule."
    return 0
  fi
  # Safety net 1: the port THIS session arrived on is always allowed too.
  local session_port
  session_port="$(_ssh_session_port)"
  if [[ -n $session_port && $session_port != "$ssh_port" ]]; then
    printf '%sYou are connected through port %s (sshd listens on %s) — allowing both.%s\n' \
      "$C_WARN" "$session_port" "$ssh_port" "$C_RESET"
    ufw allow "${session_port}/tcp" >/dev/null 2>>"$ST_LOG_FILE" ||
      log_warn "Could not allow your current session port ${session_port}."
  fi
  ufw default deny incoming >/dev/null 2>>"$ST_LOG_FILE" || log_warn "Could not set default deny incoming."
  ufw default allow outgoing >/dev/null 2>>"$ST_LOG_FILE" || log_warn "Could not set default allow outgoing."

  local ports p
  read -rp "Extra ports to allow (e.g. 443/tcp 80/tcp 51820/udp) [Enter=none]: " ports || ports=''
  if [[ -n $ports ]]; then
    local IFS=' ' # the global IFS has no space — restore word splitting here
    for p in $ports; do
      if [[ $p =~ ^[0-9]+(/(tcp|udp))?$ ]]; then
        ufw allow "$p" >/dev/null 2>>"$ST_LOG_FILE" || log_warn "Rule failed: ${p}"
      else
        log_warn "Skipped invalid port spec: ${p}"
      fi
    done
  fi

  # Safety net 2: services that listen publicly right now would go dark the
  # moment UFW denies by default. Show them and offer to keep them open.
  local open_ports='' lp
  while IFS= read -r lp; do
    [[ $lp =~ ^[0-9]+$ ]] || continue
    ufw status 2>/dev/null | grep -qE "^${lp}(/| )" && continue
    [[ $lp == "$ssh_port" || $lp == "$session_port" ]] && continue
    open_ports+="${lp} "
  done < <(listening_service_ports)
  if [[ -n $open_ports ]]; then
    printf '%sThese ports are serving clients right now but have no allow rule:%s %s\n' \
      "$C_WARN" "$C_RESET" "$open_ports"
    printf 'Enabling UFW without them would cut your users off.\n'
    if ui_confirm_yes "Allow them (tcp+udp) so nothing breaks?"; then
      for lp in $open_ports; do
        ufw allow "$lp" >/dev/null 2>>"$ST_LOG_FILE" || log_warn "Rule failed: ${lp}"
      done
    fi
  fi

  if has_cmd docker && docker ps -q 2>/dev/null | grep -q .; then
    printf '%sWarning:%s Docker publishes container ports directly in iptables and\n' "$C_WARN" "$C_RESET"
    printf 'BYPASSES UFW — published panel/node ports stay reachable regardless of\n'
    printf 'these rules (see Network tools > Docker+UFW audit).\n'
  fi

  if ui_confirm "Enable UFW now?"; then
    if ufw --force enable >/dev/null 2>>"$ST_LOG_FILE"; then
      printf '%sUFW enabled.%s\n' "$C_OK" "$C_RESET"
      ufw status verbose 2>/dev/null || log_warn "Could not print UFW status."
    else
      log_error "Enabling UFW failed — see the log."
      return 0
    fi
  fi
  printf '%sNote:%s firewall state is not covered by manifest rollback — revert with: ufw disable\n' \
    "$C_MUTED" "$C_RESET"
  log_info "UFW configured (SSH ${ssh_port}/tcp allowed)."
}

security_fail2ban() {
  ui_section "fail2ban (SSH brute-force protection)"
  printf 'fail2ban runs as a small resident service (~20 MB RAM) — the only\n'
  printf 'exception to the zero-footprint rule, and only with your consent.\n'
  ui_confirm "Install and enable fail2ban?" || return 0

  if ! has_cmd fail2ban-server && ! pkg_install fail2ban; then
    log_error "fail2ban installation failed — see the log."
    return 0
  fi

  local ssh_port
  ssh_port="$(detect_ssh_port)"
  st_track_file "$ST_F2B_JAIL"
  mkdir -p "$(dirname "$ST_F2B_JAIL")"
  cat >"$ST_F2B_JAIL" <<EOF
# Generated by ${ST_NAME} v${ST_VERSION}
[sshd]
enabled = true
port = ${ssh_port}
backend = systemd
maxretry = 5
findtime = 10m
bantime = 1h
EOF

  if has_cmd systemctl &&
    systemctl enable fail2ban >/dev/null 2>>"$ST_LOG_FILE" &&
    systemctl restart fail2ban 2>>"$ST_LOG_FILE"; then
    printf '%sfail2ban active%s (sshd jail on port %s, ban 1h after 5 tries).\n' \
      "$C_OK" "$C_RESET" "$ssh_port"
    log_info "fail2ban enabled (sshd jail, port ${ssh_port})."
  else
    log_error "fail2ban could not be enabled — see the log."
  fi
}

security_ssh() {
  ui_section "SSH hardening"
  if [[ ! -d /etc/ssh/sshd_config.d ]]; then
    log_warn "This system has no /etc/ssh/sshd_config.d — skipping (editing sshd_config in place is not safe enough)."
    return 0
  fi

  local lines=('UseDNS no')
  if [[ -s /root/.ssh/authorized_keys ]]; then
    printf 'An SSH key for root exists.\n'
    printf '%sVerify key login works in a second terminal BEFORE confirming.%s\n' "$C_WARN" "$C_RESET"
    printf 'Typing KEY-OK below means you tested it. Anything else keeps passwords on.
'
    local ack
    read -rp "Disable password authentication? [KEY-OK / Enter=no]: " ack || ack=''
    if [[ $ack == KEY-OK ]]; then
      lines+=('PasswordAuthentication no')
    fi
  else
    printf '%sNo /root/.ssh/authorized_keys found — password login stays enabled.%s\n' "$C_WARN" "$C_RESET"
  fi

  # A drop-in from an older version sorts after cloud-init and would keep
  # losing; remove it so only the winning file remains.
  if [[ -f $ST_SSHD_DROPIN_LEGACY ]]; then
    st_track_file "$ST_SSHD_DROPIN_LEGACY"
    rm -f "$ST_SSHD_DROPIN_LEGACY"
    log_info "Removed the superseded 99- SSH drop-in."
  fi

  st_track_file "$ST_SSHD_DROPIN"
  {
    printf '# Generated by %s v%s\n' "$ST_NAME" "$ST_VERSION"
    printf '%s\n' "${lines[@]}"
  } >"$ST_SSHD_DROPIN"

  if has_cmd sshd && ! sshd -t 2>>"$ST_LOG_FILE"; then
    rm -f "$ST_SSHD_DROPIN"
    log_error "sshd config validation failed — drop-in removed, nothing changed."
    return 1
  fi
  if has_cmd systemctl; then
    # Service name differs across distros (ssh on Debian/Ubuntu, sshd elsewhere).
    systemctl restart ssh 2>/dev/null || systemctl restart sshd 2>>"$ST_LOG_FILE" ||
      log_warn "Could not restart sshd — settings apply on its next restart."
  fi

  # Verify against the effective configuration, not the file we wrote.
  local effective
  for effective in "${lines[@]}"; do
    ssh_effective_matches "$effective" || {
      log_warn "SSH setting '${effective}' is NOT in effect — another drop-in overrides it (check: sshd -T)."
      printf '%sWarning:%s "%s" did not take effect — see the log.\n' "$C_WARN" "$C_RESET" "$effective"
      return 3
    }
  done

  # "${lines[*]}" would join with the global IFS's newline and break this into
  # one line per setting; the entries contain spaces, so join with ", ".
  local summary
  summary="$(
    IFS=', '
    printf '%s' "${lines[*]}"
  )"
  printf '%sApplied and verified:%s %s\n' "$C_OK" "$C_RESET" "$summary"
  log_info "SSH hardening drop-in applied and verified: ${summary}"
  return 0
}

# ssh_effective_matches "Keyword value" — is that what sshd really uses?
ssh_effective_matches() {
  has_cmd sshd || return 0 # cannot check; do not claim failure
  local keyword value actual
  keyword="${1%% *}"
  value="${1#* }"
  actual="$(sshd -T 2>/dev/null | awk -v k="${keyword,,}" '$1 == k {print $2; exit}')" || actual=''
  [[ -z $actual ]] && return 0 # keyword unknown to this sshd build
  [[ ${actual,,} == "${value,,}" ]]
}

# ssh_verify — 0 when our drop-in exists and its settings are in effect.
ssh_verify() {
  [[ -f $ST_SSHD_DROPIN ]] || return 2
  local line
  while IFS= read -r line; do
    [[ -z $line || $line == \#* ]] && continue
    ssh_effective_matches "$line" || return 3
  done <"$ST_SSHD_DROPIN"
  return 0
}

# security_node_ports — a node's API port only ever talks to its panel.
security_node_api() {
  ui_section "Restrict node API ports to the panel"
  if ! has_cmd ufw; then
    log_error "UFW is not installed — set it up first (menu option 1)."
    return 2
  fi
  printf 'Marzban-node uses 62050/62051, pg-node 62050 by default. Leaving them\n'
  printf 'open to the internet exposes the service to every scanner.\n'
  local panel_ip ports port
  read -rp "Panel IP address (empty = cancel): " panel_ip || return 2
  [[ -n $panel_ip ]] || return 2
  if ! is_valid_ip "$panel_ip"; then
    log_error "'${panel_ip}' is not a valid IP address."
    return 1
  fi
  read -rp "API ports [62050,62051]: " ports || ports=''
  ports="${ports:-62050,62051}"

  local rc=0
  while IFS= read -r port; do
    [[ $port =~ ^[0-9]+$ ]] || {
      log_warn "Skipped invalid port '${port}'."
      continue
    }
    ufw delete allow "${port}/tcp" >/dev/null 2>&1 || true # rule may simply not exist
    if ufw allow from "$panel_ip" to any port "$port" proto tcp >/dev/null 2>>"$ST_LOG_FILE"; then
      printf '  %s/tcp: only %s\n' "$port" "$panel_ip"
    else
      log_warn "Could not restrict port ${port}."
      rc=3
    fi
  done < <(ports_split "$ports")
  log_info "Node API ports restricted to ${panel_ip} (rc=${rc})."
  return "$rc"
}

# security_ssh_port — change the SSH port without risking a lockout:
# open the new port in UFW and sshd alongside the old one, verify with
# `sshd -t` and reload, wait for the user to test a second login, and only
# then close the old port.
security_ssh_port() {
  ui_section "Safe SSH port switch"
  has_cmd sshd || {
    log_error "sshd is not installed."
    return 1
  }
  local cur_port new_port dropin='/etc/ssh/sshd_config.d/01-server-tools-port.conf'
  cur_port="$(detect_ssh_port)"
  ui_kv "Current SSH port" "$cur_port"
  read -rp "New SSH port (1024-65535, empty = cancel): " new_port || return 0
  [[ -n $new_port ]] || return 0
  if ! [[ $new_port =~ ^[0-9]+$ ]] || ((new_port < 1024 || new_port > 65535)); then
    log_error "Choose a valid unprivileged port between 1024 and 65535."
    return 1
  fi
  if ((new_port == cur_port)); then
    printf 'SSH is already on port %s.\n' "$cur_port"
    return 0
  fi

  if has_cmd ufw && ufw status 2>/dev/null | grep -q '^Status: active'; then
    ufw allow "${new_port}/tcp" >/dev/null 2>>"$ST_LOG_FILE" || {
      log_error "Could not open ${new_port}/tcp in UFW — aborted before touching sshd."
      return 1
    }
    printf 'Opened %s/tcp in UFW (keeping %s/tcp open until you confirm).\n' "$new_port" "$cur_port"
  fi

  st_track_file "$dropin"
  mkdir -p "$(dirname "$dropin")"
  {
    printf '# Generated by %s v%s — temporary dual-port transition\n' "$ST_NAME" "$ST_VERSION"
    printf 'Port %s\n' "$new_port"
    printf 'Port %s\n' "$cur_port"
  } >"$dropin"

  if ! sshd -t 2>>"$ST_LOG_FILE"; then
    rm -f "$dropin"
    log_error "sshd -t rejected the port configuration — reverted."
    return 1
  fi
  local svc
  svc="$(_ssh_service)"
  systemctl reload "$svc" 2>>"$ST_LOG_FILE" || systemctl restart "$svc" 2>>"$ST_LOG_FILE" || {
    rm -f "$dropin"
    log_error "Could not reload ${svc} — reverted."
    return 1
  }
  # Ensure ISP blocker exempts the new SSH port before the user tests it.
  if [[ -n "$(config_get isp_ids '')" ]] && declare -F isp_apply >/dev/null 2>&1; then
    isp_apply >/dev/null 2>>"$ST_LOG_FILE" || log_warn "Could not refresh ISP blocker for new SSH port."
  fi

  printf '\n%sBoth ports %s and %s are now listening.%s\n' "$C_OK" "$new_port" "$cur_port" "$C_RESET"
  printf 'Open a SECOND terminal and test: ssh -p %s user@this-server\n' "$new_port"
  if ui_confirm "Did the new port ${new_port} connect successfully? (No = revert to ${cur_port})"; then
    {
      printf '# Generated by %s v%s\n' "$ST_NAME" "$ST_VERSION"
      printf 'Port %s\n' "$new_port"
    } >"$dropin"
    if sshd -t 2>>"$ST_LOG_FILE"; then
      systemctl reload "$svc" 2>>"$ST_LOG_FILE" || systemctl restart "$svc" 2>>"$ST_LOG_FILE" || true
      if has_cmd ufw && ufw status 2>/dev/null | grep -q '^Status: active'; then
        ufw delete allow "${cur_port}/tcp" >/dev/null 2>&1 || true
      fi
      if [[ -n "$(config_get isp_ids '')" ]] && declare -F isp_apply >/dev/null 2>&1; then
        isp_apply >/dev/null 2>>"$ST_LOG_FILE" || log_warn "Could not refresh ISP blocker."
      fi
      if has_cmd fail2ban-client && systemctl is-active --quiet fail2ban 2>/dev/null; then
        fail2ban-client reload >/dev/null 2>>"$ST_LOG_FILE" || log_warn "fail2ban reload failed."
      fi
      printf '%sSSH switched to port %s (old port %s closed).%s\n' "$C_OK" "$new_port" "$cur_port" "$C_RESET"
      log_info "SSH port switched from ${cur_port} to ${new_port}."
    else
      log_warn "sshd -t failed when removing old port; keeping both open."
      return 3
    fi
  else
    rm -f "$dropin"
    systemctl reload "$svc" 2>>"$ST_LOG_FILE" || systemctl restart "$svc" 2>>"$ST_LOG_FILE" || true
    if [[ -n "$(config_get isp_ids '')" ]] && declare -F isp_apply >/dev/null 2>&1; then
      isp_apply >/dev/null 2>>"$ST_LOG_FILE" || true
    fi
    printf '%sReverted to SSH port %s.%s\n' "$C_WARN" "$cur_port" "$C_RESET"
    log_info "SSH port switch cancelled; reverted to ${cur_port}."
  fi
  return 0
}

readonly ST_DOCKER_GUARD_CHAIN='st-docker-guard'
readonly ST_DOCKER_GUARD_SCRIPT='/etc/server-tools/docker-guard.sh'
readonly ST_DOCKER_GUARD_UNIT='/etc/systemd/system/server-tools-docker-guard.service'

_docker_guard_teardown() {
  local tool
  for tool in iptables ip6tables; do
    has_cmd "$tool" || continue
    while "$tool" -D DOCKER-USER -j "$ST_DOCKER_GUARD_CHAIN" 2>/dev/null; do
      :
    done
    if "$tool" -n -L "$ST_DOCKER_GUARD_CHAIN" >/dev/null 2>&1; then
      "$tool" -F "$ST_DOCKER_GUARD_CHAIN" 2>>"$ST_LOG_FILE" || true
      "$tool" -X "$ST_DOCKER_GUARD_CHAIN" 2>>"$ST_LOG_FILE" || true
    fi
  done
}

# _docker_guard_apply_tool TOOL IFACES PORTS — install st-docker-guard without
# flushing DOCKER-USER (preserving st-isp-fwd at rule 1).
_docker_guard_apply_tool() {
  local tool="$1" ifaces="$2" allow_ports="$3" iface
  "$tool" -n -L DOCKER-USER >/dev/null 2>&1 || return 0
  "$tool" -n -L "$ST_DOCKER_GUARD_CHAIN" >/dev/null 2>&1 || "$tool" -N "$ST_DOCKER_GUARD_CHAIN" 2>>"$ST_LOG_FILE" || return 1
  "$tool" -F "$ST_DOCKER_GUARD_CHAIN" 2>>"$ST_LOG_FILE" || return 1
  "$tool" -A "$ST_DOCKER_GUARD_CHAIN" -m conntrack --ctstate ESTABLISHED,RELATED -j RETURN 2>>"$ST_LOG_FILE" || return 1
  while IFS= read -r iface; do
    [[ -n $iface ]] || continue
    "$tool" -A "$ST_DOCKER_GUARD_CHAIN" -i "$iface" -m conntrack --ctstate NEW -p tcp -m multiport --dports "$allow_ports" -j RETURN 2>>"$ST_LOG_FILE" ||
      log_warn "Could not add TCP allow rule for ${allow_ports} (${tool}/${iface})."
    "$tool" -A "$ST_DOCKER_GUARD_CHAIN" -i "$iface" -m conntrack --ctstate NEW -p udp -m multiport --dports "$allow_ports" -j RETURN 2>>"$ST_LOG_FILE" ||
      log_warn "Could not add UDP allow rule for ${allow_ports} (${tool}/${iface})."
    "$tool" -A "$ST_DOCKER_GUARD_CHAIN" -i "$iface" -j DROP 2>>"$ST_LOG_FILE" || return 1
  done <<<"$ifaces"
  "$tool" -A "$ST_DOCKER_GUARD_CHAIN" -j RETURN 2>>"$ST_LOG_FILE" || return 1

  # Hook into DOCKER-USER AFTER st-isp-fwd if present, else at end/bottom.
  while "$tool" -D DOCKER-USER -j "$ST_DOCKER_GUARD_CHAIN" 2>/dev/null; do
    :
  done
  if "$tool" -S DOCKER-USER 2>/dev/null | grep -q -- "-j ${ST_ISP_CHAIN_FWD:-st-isp-fwd}"; then
    "$tool" -I DOCKER-USER 2 -j "$ST_DOCKER_GUARD_CHAIN" 2>>"$ST_LOG_FILE" || return 1
  else
    "$tool" -I DOCKER-USER 1 -j "$ST_DOCKER_GUARD_CHAIN" 2>>"$ST_LOG_FILE" || return 1
  fi
}

# security_docker_ufw — close the Docker+UFW bypass by managing st-docker-guard
# in DOCKER-USER (IPv4 + IPv6, persisted via oneshot unit).
security_docker_ufw() {
  ui_section "Docker + UFW guard (DOCKER-USER)"
  if ! has_cmd docker || ! has_cmd iptables; then
    printf 'Docker or iptables is not installed on this host.\n'
    return 0
  fi
  if ! iptables -n -L DOCKER-USER >/dev/null 2>&1; then
    printf 'DOCKER-USER chain does not exist (Docker daemon not running).\n'
    return 0
  fi

  local ifaces allow_ports
  ifaces="$(net_public_ifaces)" || ifaces=''
  [[ -n $ifaces ]] || {
    log_error "Could not detect any public interface."
    return 1
  }
  ui_kv "Public interface(s)" "${ifaces//$'\n'/, }"
  printf 'Docker bypasses UFW by inserting rules before UFW sees packets.\n'
  printf 'This guard keeps established connections and your chosen ports open,\n'
  printf 'and drops all other unsolicited inbound traffic to containers.\n\n'
  read -rp "Container ports to keep PUBLIC (e.g. 443,80,8443; empty = cancel): " allow_ports || return 0
  allow_ports="${allow_ports// /}"
  [[ -n $allow_ports ]] || return 0
  _isp_csv_valid port "$allow_ports" || {
    log_error "Invalid port list '${allow_ports}'."
    return 1
  }

  _docker_guard_apply_tool iptables "$ifaces" "$allow_ports" || return 1
  if has_cmd ip6tables; then
    _docker_guard_apply_tool ip6tables "$ifaces" "$allow_ports" || log_warn "Could not apply IPv6 Docker guard."
  fi

  if [[ -d /etc/systemd/system ]] && has_cmd systemctl; then
    st_track_file "$ST_DOCKER_GUARD_SCRIPT"
    mkdir -p "$(dirname "$ST_DOCKER_GUARD_SCRIPT")"
    {
      printf '#!/usr/bin/env bash\nset -u\n'
      printf 'for tool in iptables ip6tables; do\n'
      printf '  command -v "$tool" >/dev/null 2>&1 || continue\n'
      printf '  "$tool" -n -L DOCKER-USER >/dev/null 2>&1 || continue\n'
      printf '  "$tool" -n -L %s >/dev/null 2>&1 || "$tool" -N %s\n' "$ST_DOCKER_GUARD_CHAIN" "$ST_DOCKER_GUARD_CHAIN"
      printf '  "$tool" -F %s\n' "$ST_DOCKER_GUARD_CHAIN"
      printf '  "$tool" -A %s -m conntrack --ctstate ESTABLISHED,RELATED -j RETURN\n' "$ST_DOCKER_GUARD_CHAIN"
      while IFS= read -r iface; do
        [[ -n $iface ]] || continue
        printf '  "$tool" -A %s -i %s -m conntrack --ctstate NEW -p tcp -m multiport --dports %s -j RETURN\n' "$ST_DOCKER_GUARD_CHAIN" "$iface" "$allow_ports"
        printf '  "$tool" -A %s -i %s -m conntrack --ctstate NEW -p udp -m multiport --dports %s -j RETURN\n' "$ST_DOCKER_GUARD_CHAIN" "$iface" "$allow_ports"
        printf '  "$tool" -A %s -i %s -j DROP\n' "$ST_DOCKER_GUARD_CHAIN" "$iface"
      done <<<"$ifaces"
      printf '  "$tool" -A %s -j RETURN\n' "$ST_DOCKER_GUARD_CHAIN"
      printf '  while "$tool" -D DOCKER-USER -j %s 2>/dev/null; do :; done\n' "$ST_DOCKER_GUARD_CHAIN"
      printf '  "$tool" -A DOCKER-USER -j %s\n' "$ST_DOCKER_GUARD_CHAIN"
      printf 'done\n'
    } >"$ST_DOCKER_GUARD_SCRIPT"
    chmod 0755 "$ST_DOCKER_GUARD_SCRIPT"

    st_track_file "$ST_DOCKER_GUARD_UNIT"
    cat >"$ST_DOCKER_GUARD_UNIT" <<EOF
# Generated by ${ST_NAME} v${ST_VERSION}
[Unit]
Description=ServerTools Docker + UFW guard (oneshot, exits after boot)
After=docker.service network-online.target
Wants=network-online.target

[Service]
Type=oneshot
RemainAfterExit=yes
ExecStart=${ST_DOCKER_GUARD_SCRIPT}

[Install]
WantedBy=multi-user.target
EOF
    systemctl daemon-reload 2>>"$ST_LOG_FILE" || log_warn "daemon-reload failed."
    if systemctl enable server-tools-docker-guard.service >/dev/null 2>>"$ST_LOG_FILE"; then
      manifest_add unit server-tools-docker-guard.service
    else
      log_warn "Could not enable boot persistence for Docker guard."
    fi
  fi

  printf '%sDOCKER-USER guarded (%s) for ports: %s%s\n' "$C_OK" "$ST_DOCKER_GUARD_CHAIN" "$allow_ports" "$C_RESET"
  log_info "DOCKER-USER guarded via ${ST_DOCKER_GUARD_CHAIN} for ports ${allow_ports}."
  return 0
}

# security_flood_guard — optional L4 hashlimit rate-limit on SSH / panel ports
# (never applied to multiplexed VPN data ports like 443).
security_flood_guard() {
  ui_section "Control-port flood guard (SSH / panel)"
  has_cmd iptables || {
    log_error "iptables is required."
    return 1
  }
  local ssh_port ports p
  ssh_port="$(detect_ssh_port)"
  printf 'Rate-limits new TCP connections (20/min, burst 30) per source IP on\n'
  printf 'control ports ONLY. Never add VPN data ports (like 443) here.\n\n'
  read -rp "Ports to protect [${ssh_port}]: " ports || return 0
  ports="${ports:-$ssh_port}"
  ports="${ports// /}"
  _isp_csv_valid port "$ports" || {
    log_error "Invalid port list '${ports}'."
    return 1
  }
  while IFS= read -r p; do
    [[ $p =~ ^[0-9]+$ ]] || continue
    iptables -D INPUT -p tcp --dport "$p" -m conntrack --ctstate NEW -m hashlimit --hashlimit-name "st-fg-${p}" --hashlimit-above 20/min --hashlimit-burst 30 --hashlimit-mode srcip -j DROP 2>/dev/null || true
    if iptables -I INPUT 1 -p tcp --dport "$p" -m conntrack --ctstate NEW -m hashlimit --hashlimit-name "st-fg-${p}" --hashlimit-above 20/min --hashlimit-burst 30 --hashlimit-mode srcip -j DROP 2>>"$ST_LOG_FILE"; then
      printf '  %s/tcp: rate-limited (20/min, burst 30)\n' "$p"
    else
      log_warn "Could not add flood guard on port ${p}."
    fi
  done < <(ports_split "$ports")
  return 0
}

security_menu() {
  local choice
  while true; do
    ui_logo
    ui_title "Security (Layer 3 — optional, consent-based)"
    ui_menu_item 1 "UFW firewall" "SSH-safe setup, extra ports, Docker warning"
    ui_menu_item 2 "fail2ban" "SSH brute-force bans (resident service ~20 MB)"
    ui_menu_item 3 "SSH hardening" "UseDNS off, optional key-only login (validated)"
    ui_menu_item 4 "Restrict node API" "panel-only access to 62050/62051"
    ui_menu_item 5 "Iran ISP blocker" "block or allow-only Iranian ISP ranges"
    ui_menu_item 6 "Safe SSH port switch" "change SSH port with zero-lockout check"
    ui_menu_item 7 "Docker + UFW guard" "enforce allowed ports on DOCKER-USER"
    ui_menu_item 8 "Control-port flood guard" "hashlimit rate-limit on SSH / panel ports"
    ui_menu_item 0 "Back"
    read -rp "$(_ui_prompt)" choice || return 0
    case "${choice:-}" in
      1)
        security_ufw
        ui_pause
        ;;
      2)
        security_fail2ban
        ui_pause
        ;;
      3)
        security_ssh || true # outcome already reported to the user
        ui_pause
        ;;
      4)
        security_node_api || true
        ui_pause
        ;;
      5) isp_menu ;;
      6)
        security_ssh_port || true
        ui_pause
        ;;
      7)
        security_docker_ufw || true
        ui_pause
        ;;
      8)
        security_flood_guard || true
        ui_pause
        ;;
      0) return 0 ;;
      *)
        printf '%sInvalid choice.%s\n' "$C_ERR" "$C_RESET"
        sleep 1
        ;;
    esac
  done
}
