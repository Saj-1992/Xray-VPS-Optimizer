# shellcheck shell=bash
# ============================================================================
# modules/doctor.sh — health check and drift detection (`--verify`).
#
# The verify contract every module follows:
#   0  applied and in effect
#   2  not configured by ServerTools (nothing to check)
#   3  configured but the live system disagrees — drift
#
# A kernel upgrade, a panel installer or a hand edit can undo tuning without
# telling anyone; this is where that becomes visible.
# ============================================================================

# Registry: "label|verify function|repair hint"
readonly -a ST_DOCTOR_CHECKS=(
  'Kernel tuning (sysctl)|sysctl_verify|re-run Quick Optimize'
  'Queue discipline (fq_codel)|qdisc_verify|re-run Quick Optimize'
  'CPU/NIC performance|perf_verify|re-run Quick Optimize'
  'DNS servers|dns_verify|Quick Optimize, then pick the provider again'
  'File limits (nofile)|limits_verify|re-run Quick Optimize'
  'Running proxies: file limit|limits_live_verify|restart the proxy service or container (Quick Optimize offers it)'
  'Swap|swap_verify|Custom Optimize, enable the swap step'
  'SSH hardening|ssh_verify|Security menu, option 3'
  'Proxy priority|priority_verify|Tools, option p'
  'Iran ISP blocker|isp_verify|Security, option 5 (Update lists)'
  'Survives reboot|persist_verify|st repair'
  'MSS clamping|mss_verify|Tools, option 5 (Smart MTU/MSS)'
  'Conntrack NOTRACK|notrack_verify|Network tools, option n'
  'IPv6 disabled|ipv6_verify|Network tools, IPv6 control — disable again'
  'NTP clock sync|time_verify|timedatectl set-ntp true (or chronyc makestep)'
  'TLS certificates|certs_check|renew expiring certificate before <7d'
)

ST_DOCTOR_DRIFT=0
ST_DOCTOR_OK=0
ST_DOCTOR_NA=0

# _doctor_run_check LABEL FN HINT — one row of the report.
_doctor_run_check() {
  local label="$1" fn="$2" hint="$3" rc=0
  declare -F "$fn" >/dev/null 2>&1 || return 0
  "$fn" || rc=$?
  case "$rc" in
    0)
      ST_DOCTOR_OK=$((ST_DOCTOR_OK + 1))
      printf '  %s%-26s%s %sOK%s\n' "$C_KEY" "$label" "$C_RESET" "$C_OK" "$C_RESET"
      ;;
    2)
      ST_DOCTOR_NA=$((ST_DOCTOR_NA + 1))
      printf '  %s%-26s%s %snot configured%s\n' "$C_KEY" "$label" "$C_RESET" "$C_MUTED" "$C_RESET"
      ;;
    *)
      ST_DOCTOR_DRIFT=$((ST_DOCTOR_DRIFT + 1))
      printf '  %s%-26s%s %sDRIFT%s — %s\n' "$C_KEY" "$label" "$C_RESET" "$C_WARN" "$C_RESET" "$hint"
      ;;
  esac
}

# _doctor_json — machine-readable result for fleet automation.
_doctor_json() {
  local entry label fn hint rc first=1
  printf '{"version":"%s","host":"%s","checks":[' \
    "$(json_escape "$ST_VERSION")" "$(json_escape "$(hostname 2>/dev/null || printf 'unknown')")"
  for entry in "${ST_DOCTOR_CHECKS[@]}"; do
    IFS='|' read -r label fn hint <<<"$entry"
    declare -F "$fn" >/dev/null 2>&1 || continue
    rc=0
    "$fn" || rc=$?
    ((first)) || printf ','
    first=0
    case "$rc" in
      0) printf '{"check":"%s","status":"ok"}' "$(json_escape "$label")" ;;
      2) printf '{"check":"%s","status":"not_configured"}' "$(json_escape "$label")" ;;
      *) printf '{"check":"%s","status":"drift","hint":"%s"}' "$(json_escape "$label")" "$(json_escape "$hint")" ;;
    esac
    case "$rc" in
      0 | 2) : ;;
      *) ST_DOCTOR_DRIFT=$((ST_DOCTOR_DRIFT + 1)) ;;
    esac
  done
  printf '],"drift":%d,"profile":"%s","tier":"%s"}\n' \
    "$ST_DOCTOR_DRIFT" "$(json_escape "$(config_get last_profile none)")" "$(json_escape "$(config_get last_tier -)")"
}

# doctor_run — the whole report. Returns 0 when healthy, 3 on drift.
doctor_run() {
  ST_DOCTOR_DRIFT=0
  ST_DOCTOR_OK=0
  ST_DOCTOR_NA=0

  if ((ST_OPT_JSON)); then
    _doctor_json
    ((ST_DOCTOR_DRIFT > 0)) && return 3
    return 0
  fi

  ui_logo
  ui_title "Doctor — is everything still in effect?"
  ui_section "Checks"
  local entry label fn hint
  for entry in "${ST_DOCTOR_CHECKS[@]}"; do
    IFS='|' read -r label fn hint <<<"$entry"
    _doctor_run_check "$label" "$fn" "$hint"
  done
  ui_hr

  # Listening ports that appeared after the last apply are a silent hazard:
  # an outgoing connection can steal a port a node still needs.
  local unreserved
  unreserved="$(_doctor_unreserved_ports)"
  if [[ -n $unreserved ]]; then
    ST_DOCTOR_DRIFT=$((ST_DOCTOR_DRIFT + 1))
    printf '  %s%-26s%s %sDRIFT%s — %s not reserved; re-run Quick Optimize\n' \
      "$C_KEY" "Reserved service ports" "$C_RESET" "$C_WARN" "$C_RESET" "$unreserved"
    ui_hr
  fi

  ui_section "Effect since the last baseline"
  snapshot_report || printf '  (no baseline yet — it is taken on the next optimize run)\n'
  ui_hr

  if ((ST_DOCTOR_DRIFT > 0)); then
    printf '%s%d check(s) drifted%s · %d OK · %d not configured\n' \
      "$C_WARN" "$ST_DOCTOR_DRIFT" "$C_RESET" "$ST_DOCTOR_OK" "$ST_DOCTOR_NA"
    printf 'Run "st --dry-run" to see exactly which kernel keys differ.\n'
    return 3
  fi
  printf '%sEverything ServerTools configured is still in effect.%s (%d OK, %d not configured)\n' \
    "$C_OK" "$C_RESET" "$ST_DOCTOR_OK" "$ST_DOCTOR_NA"
  return 0
}

# _doctor_unreserved_ports — listening ports inside the ephemeral range that
# the current sysctl file does not reserve (typically inbounds added later).
_doctor_unreserved_ports() {
  [[ -f $ST_SYSCTL_FILE ]] || return 0
  local reserved port missing=''
  reserved="$(awk -F'= *' '/ip_local_reserved_ports/ {print $2; exit}' "$ST_SYSCTL_FILE")" || reserved=''
  [[ -n $reserved ]] || return 0

  # Same source as the apply step, so a service that started later shows up
  # while transient proxy sockets do not raise a false alarm.
  while IFS= read -r port; do
    [[ $port =~ ^[0-9]+$ ]] || continue
    _port_in_reserved_list "$port" "$reserved" || missing+="${port} "
  done < <(listening_service_ports)

  printf '%s' "${missing% }"
}

# _port_in_reserved_list PORT LIST — LIST holds numbers and "a-b" ranges.
_port_in_reserved_list() {
  local port="$1" item low high
  while IFS= read -r item; do
    if [[ $item == *-* ]]; then
      low="${item%%-*}"
      high="${item##*-}"
      [[ $low =~ ^[0-9]+$ && $high =~ ^[0-9]+$ ]] || continue
      if ((port >= low && port <= high)); then return 0; fi
    elif [[ $item == "$port" ]]; then
      return 0
    fi
  done < <(ports_split "$2")
  return 1
}

# doctor_advise — read-only adaptive kernel & traffic advisor (`st advise`).
# Correlates live TcpExt, Udp, softnet_stat, and conntrack counters into
# ranked, concrete recommendations with zero runtime footprint.
doctor_advise() {
  ui_logo
  ui_title "Adaptive Kernel & Traffic Advisor"
  local advice=0

  if [[ -r /proc/net/netstat ]]; then
    local lo ld
    IFS=' ' read -r lo ld < <(awk '/^TcpExt:/ {if (!h) {for (i=1;i<=NF;i++) idx[$i]=i; h=1; next} print $idx["ListenOverflows"]+0, $idx["ListenDrops"]+0; exit}' /proc/net/netstat 2>/dev/null) || {
      lo=0
      ld=0
    }
    if ((lo > 0 || ld > 0)); then
      printf '  %s  ListenOverflows=%s ListenDrops=%s — raise somaxconn / move up a tier (st go --tier L)\n' \
        "$(ui_badge warn)" "$lo" "$ld"
      advice=$((advice + 1))
    fi
  fi

  if [[ -r /proc/net/snmp ]]; then
    local ur us
    IFS=' ' read -r ur us < <(awk '/^Udp:/ {if (!h) {for (i=1;i<=NF;i++) idx[$i]=i; h=1; next} print $idx["RcvbufErrors"]+0, $idx["SndbufErrors"]+0; exit}' /proc/net/snmp 2>/dev/null) || {
      ur=0
      us=0
    }
    if ((ur > 0 || us > 0)); then
      printf '  %s  UDP buffer errors (Rcv=%s Snd=%s) — raise rmem_max/wmem_max for QUIC/WireGuard\n' \
        "$(ui_badge warn)" "$ur" "$us"
      advice=$((advice + 1))
    fi
  fi

  if [[ -r /proc/net/softnet_stat ]]; then
    local sq
    sq="$(awk '{s += strtonum("0x" $3)} END {print s+0}' /proc/net/softnet_stat 2>/dev/null)" || sq=0
    if ((sq > 100)); then
      printf '  %s  SoftIRQ time_squeeze=%s — enable RPS/XPS and higher netdev_budget (st go --tier L)\n' \
        "$(ui_badge warn)" "$sq"
      advice=$((advice + 1))
    fi
  fi

  local ct_cnt ct_max
  ct_cnt="$(sysctl_get net.netfilter.nf_conntrack_count)"
  ct_max="$(sysctl_get net.netfilter.nf_conntrack_max)"
  if [[ $ct_cnt =~ ^[0-9]+$ && $ct_max =~ ^[0-9]+$ && $ct_max -gt 0 ]]; then
    if ((ct_cnt * 100 / ct_max >= 70)); then
      printf '  %s  Conntrack at %d%% (%s/%s) — raise --users or exempt Xray ports with NOTRACK\n' \
        "$(ui_badge warn)" "$((ct_cnt * 100 / ct_max))" "$ct_cnt" "$ct_max"
      advice=$((advice + 1))
    fi
  fi

  if ((advice == 0)); then
    printf '  %s  No kernel bottlenecks detected in live counters.\n' "$(ui_badge ok)"
  fi
  return 0
}
