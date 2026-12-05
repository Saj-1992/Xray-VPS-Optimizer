# shellcheck shell=bash
# ============================================================================
# modules/diag.sh — read-only network and system diagnostics.
# ============================================================================

# Format: label|ip
readonly -a ST_PING_TARGETS=(
  'Iran - TCI (217.218.127.127)|217.218.127.127'
  'Iran - Shecan (178.22.122.100)|178.22.122.100'
  'Global - Cloudflare (1.1.1.1)|1.1.1.1'
  'Global - Google (8.8.8.8)|8.8.8.8'
)

# _tcp_probe_ms HOST PORT â€” real TCP handshake time in ms (bash /dev/tcp or curl).
_tcp_probe_ms() {
  local host="$1" port="${2:-443}"
  if has_cmd curl; then
    local t
    t="$(curl -o /dev/null -sS --max-time 2 -w '%{time_connect}' "https://${host}:${port}" 2>/dev/null)" || t=''
    if [[ -n $t && $t != 0.000000 ]]; then
      awk -v s="$t" 'BEGIN {printf "%.1f", s * 1000}'
      return 0
    fi
  fi
  return 1
}

tools_ping_matrix() {
  ui_section "Iran & global route quality (ICMP + Jitter + TCP/443)"
  if ! has_cmd ping; then
    printf 'ping is not available on this system.\n'
    return 0
  fi
  printf 'Measures ICMP latency/jitter/loss and real TCP/443 handshake time.\n\n'
  local entry label ip out loss avg mdev tcp_ms
  for entry in "${ST_PING_TARGETS[@]}"; do
    IFS='|' read -r label ip <<<"$entry"
    out="$(ping -c 4 -W 1 "$ip" 2>/dev/null)" || out=''
    loss="$(grep -oE '[0-9]+(\.[0-9]+)?% packet loss' <<<"$out" | cut -d'%' -f1)" || loss=''
    avg="$(awk -F'/' '/rtt|round-trip/ {print $5; exit}' <<<"$out")" || avg=''
    mdev="$(awk -F'/' '/rtt|round-trip/ {gsub(/ ms.*/, "", $7); print $7; exit}' <<<"$out")" || mdev=''
    tcp_ms="$(_tcp_probe_ms "$ip" 443)" || tcp_ms='-'
    if [[ -n $avg ]]; then
      printf '  %-36s loss %3s%%   avg %6s ms (jitter %s)   tcp443 %s ms\n' \
        "$label" "${loss:-?}" "$avg" "${mdev:-?}" "$tcp_ms"
    else
      printf '  %-36s %sunreachable%s   (tcp443 %s ms)\n' "$label" "$C_ERR" "$C_RESET" "$tcp_ms"
    fi
  done
}

tools_tcp_status() {
  ui_section "TCP / UDP / conntrack live status"
  ui_kv "Congestion" "$(sysctl_get net.ipv4.tcp_congestion_control)"
  ui_kv "Qdisc" "$(sysctl_get net.core.default_qdisc)"
  ui_kv "Available cc" "$(sysctl_get net.ipv4.tcp_available_congestion_control)"
  ui_kv "IPv4 forward" "$(sysctl_get net.ipv4.ip_forward)"
  ui_kv "IPv6 forward" "$(sysctl_get net.ipv6.conf.all.forwarding)"

  local count max
  count="$(sysctl_get net.netfilter.nf_conntrack_count)"
  max="$(sysctl_get net.netfilter.nf_conntrack_max)"
  if [[ $count =~ ^[0-9]+$ && $max =~ ^[0-9]+$ && $max -gt 0 ]]; then
    ui_kv "Conntrack" "${count} / ${max} ($((count * 100 / max))% used)"
  else
    ui_kv "Conntrack" "module not loaded"
  fi

  local iface qstat
  iface="$(net_default_iface)" || iface=''
  if [[ -n $iface ]] && has_cmd tc; then
    qstat="$(tc -s qdisc show dev "$iface" 2>/dev/null | grep -oE 'dropped [0-9]+, overlimits [0-9]+, requeues [0-9]+' | head -n1)" || qstat=''
    [[ -n $qstat ]] && ui_kv "Qdisc (${iface})" "$qstat"
  fi

  if [[ -r /proc/net/snmp ]]; then
    local udp_err
    udp_err="$(awk '/^Udp:/ {if (!h) {for (i=1;i<=NF;i++) idx[$i]=i; h=1; next} printf "RcvbufErrors=%s SndbufErrors=%s", $idx["RcvbufErrors"], $idx["SndbufErrors"]; exit}' /proc/net/snmp 2>/dev/null)" || udp_err=''
    [[ -n $udp_err ]] && ui_kv "UDP buffer errs" "$udp_err"
  fi
  _netstat_tcpext
}

# _netstat_tcpext â€” parse /proc/net/netstat TcpExt counters for accept-queue
# drops and SYN retransmits.
_netstat_tcpext() {
  [[ -r /proc/net/netstat ]] || return 0
  local line
  line="$(awk '/^TcpExt:/ {if (!h) {for (i=1;i<=NF;i++) idx[$i]=i; h=1; next} printf "ListenOverflows=%s ListenDrops=%s TCPSynRetrans=%s", $idx["ListenOverflows"]+0, $idx["ListenDrops"]+0, $idx["TCPSynRetrans"]+0; exit}' /proc/net/netstat 2>/dev/null)" || line=''
  [[ -n $line ]] && ui_kv "TcpExt" "$line"
  return 0
}

tools_listening_ports() {
  ui_section "Listening ports"
  if ! has_cmd ss; then
    printf 'ss (iproute2) is not available.\n'
    return 0
  fi
  # Display-only snapshot, capped with awk: `head` would SIGPIPE ss under
  # pipefail and turn a fine listing into a spurious warning.
  ss -tulnp 2>/dev/null | awk 'NR <= 30' || log_warn "Could not list sockets."
}

# Ookla speedtest CLI â€” the accurate, reliable path: it uses Ookla's own
# protocol and a nearby server, so it sidesteps the Cloudflare 403s / inbound
# throttling some hosts (notably in Iran) hit on plain HTTP tests. Fetched on
# demand, run once and deleted â€” zero persistent footprint (rule 1).
tools_watch() {
  if [[ ! -t 0 ]]; then
    printf 'The live view needs an interactive terminal.\n'
    return 2
  fi
  local iface rx_prev tx_prev rx tx ct max sockets key
  iface="$(net_default_iface)" || iface=''
  if [[ -z $iface || ! -r /sys/class/net/${iface}/statistics/rx_bytes ]]; then
    printf 'Cannot read interface counters for the live view.\n'
    return 2
  fi
  rx_prev="$(cat "/sys/class/net/${iface}/statistics/rx_bytes")"
  tx_prev="$(cat "/sys/class/net/${iface}/statistics/tx_bytes")"

  while true; do
    sleep 2
    rx="$(cat "/sys/class/net/${iface}/statistics/rx_bytes")"
    tx="$(cat "/sys/class/net/${iface}/statistics/tx_bytes")"
    ct="$(sysctl_get net.netfilter.nf_conntrack_count)"
    max="$(sysctl_get net.netfilter.nf_conntrack_max)"
    sockets="$(awk '/^TCP:/ {print $3; exit}' /proc/net/sockstat 2>/dev/null)" || sockets='?'

    clear 2>/dev/null || true # cosmetic only
    ui_title "Live view â€” ${iface} (press q to quit)"
    ui_kv "Traffic" "$(awk -v r=$((rx - rx_prev)) -v t=$((tx - tx_prev)) \
      'BEGIN {printf "down %.2f Mbit/s آ· up %.2f Mbit/s", r * 8 / 2000000, t * 8 / 2000000}')"
    ui_kv "TCP sockets" "$sockets"
    if [[ $ct =~ ^[0-9]+$ && $max =~ ^[0-9]+$ && $max -gt 0 ]]; then
      ui_kv "Conntrack" "${ct} / ${max} ($((ct * 100 / max))%)"
    else
      ui_kv "Conntrack" "module not loaded"
    fi
    ui_kv "Load" "$(load_avg)"
    ui_kv "RAM available" "$(awk '/^MemAvailable:/ {printf "%d MB", $2 / 1024; exit}' /proc/meminfo)"
    rx_prev="$rx"
    tx_prev="$tx"

    # Non-blocking key check: the sleep above paces the loop.
    if read -rsn1 -t 0.01 key && [[ ${key,,} == q ]]; then
      printf '\n'
      return 0
    fi
  done
}

# tools_report â€” plain-text support bundle (also behind --report). Printed
# to stdout AND saved, so users can paste it into an issue/ticket directly.
tools_report() {
  local out="${ST_LIB_DIR}/report-${ST_RUN_ID}.txt"
  {
    printf '=== %s support report v%s â€” %s ===\n\n' "$ST_NAME" "$ST_VERSION" "$(date '+%F %T')"
    printf -- '--- System\n'
    printf 'OS: %s\nKernel: %s\nVirt: %s\nUptime: %s\n' \
      "$(os_pretty_name)" "$(kernel_release)" "$(detect_virt)" "$(uptime_pretty)"
    printf 'CPU: %s (%s cores)\nRAM: %s MB\nLoad: %s\n\n' \
      "$(cpu_model)" "$(cpu_cores)" "$(mem_total_mb)" "$(load_avg)"
    printf -- '--- Workload\n'
    printf 'Detected: %s\n' "$(detect_summary)"
    printf 'Saved profile/tier: %s / %s\n\n' \
      "$(config_get last_profile none)" "$(config_get last_tier -)"
    printf -- '--- DNS\n'
    printf 'Resolver stack: %s\n' "$(dns_stack)"
    printf 'Servers in effect: %s\n' "$(dns_effective_servers)"
    printf 'DNS over TLS: %s\n\n' "$(dns_over_tls_state)"
    printf -- '--- Kernel tuning (live)\n'
    local key
    for key in net.ipv4.tcp_congestion_control net.core.default_qdisc \
      net.ipv4.tcp_mtu_probing net.ipv4.ip_forward net.ipv6.conf.all.forwarding \
      net.core.somaxconn net.core.rmem_max net.netfilter.nf_conntrack_max \
      net.netfilter.nf_conntrack_count fs.file-max vm.swappiness; do
      printf '%s = %s\n' "$key" "$(sysctl_get "$key")"
    done
    printf 'nofile soft/hard: %s / %s\n\n' \
      "$(ulimit -Sn 2>/dev/null || printf '?')" "$(ulimit -Hn 2>/dev/null || printf '?')"
    printf -- '--- Swap\n'
    if [[ -r /proc/swaps ]]; then cat /proc/swaps; else printf 'unavailable\n'; fi
    printf '\n'
    printf -- '--- Manifest (last 15 changes)\n'
    if [[ -f $ST_MANIFEST_FILE ]]; then
      awk 'NR > 1' "$ST_MANIFEST_FILE" | tail -n 15
    else
      printf 'no manifest yet\n'
    fi
    printf '\n'
    printf -- '--- Log (last 30 lines)\n'
    if [[ -f $ST_LOG_FILE ]]; then tail -n 30 "$ST_LOG_FILE"; else printf 'no log yet\n'; fi
    printf '\n=== end of report ===\n'
  } | tee "$out"
  printf '\n%sSaved:%s %s\n' "$C_OK" "$C_RESET" "$out"
  log_info "Support report written to ${out}."
}

# --- Peer iperf3, Reality SNI, NIC ring, XanMod check, Safe Disk Cleaner ------

# tools_iperf3 â€” guided single-shot iperf3 test between two nodes (Iran <-> foreign).
tools_sni_check() {
  ui_section "Reality SNI validator"
  has_cmd openssl || {
    log_error "openssl is required."
    return 1
  }
  local host port=443 out tls alpn kex verify_rc tcp_ms
  read -rp "Target SNI domain (e.g. www.google.com, yahoo.com): " host || return 0
  host="${host// /}"
  [[ -n $host ]] || return 0

  out="$(printf '' | timeout 5 openssl s_client -connect "${host}:${port}" -servername "$host" -tls1_3 -alpn h2 2>&1)" || true
  tls="$(awk -F': *' '/Protocol[[:space:]]*:/ {print $2; exit}' <<<"$out")"
  alpn="$(awk -F': *' '/ALPN protocol:/ {print $2; exit}' <<<"$out")"
  kex="$(awk -F': *' '/Server Temp Key:/ {print $2; exit}' <<<"$out")"
  verify_rc="$(awk -F': *' '/Verify return code:/ {print $2; exit}' <<<"$out")"
  tcp_ms="$(_tcp_probe_ms "$host" "$port")" || tcp_ms='-'

  ui_kv "Target" "${host}:${port}"
  ui_kv "TCP+TLS ping" "${tcp_ms} ms"
  ui_kv "Protocol" "${tls:-none}"
  ui_kv "ALPN" "${alpn:-none}"
  ui_kv "Key exchange" "${kex:-unknown}"
  ui_kv "Cert verify" "${verify_rc:-unknown}"

  if [[ $tls == *TLSv1.3* && $alpn == *h2* && $kex == *X25519* ]]; then
    printf '\n%sGOOD for Reality:%s supports TLS 1.3 + h2 + X25519.\n' "$C_OK" "$C_RESET"
  else
    printf '\n%sNOT ideal for Reality:%s missing TLSv1.3, ALPN h2, or X25519.\n' "$C_WARN" "$C_RESET"
  fi
}

# tools_nic_ring â€” inspect and optionally raise NIC RX/TX ring buffers.
tools_xanmod_check() {
  ui_section "XanMod / BBRv3 compatibility check"
  local virt arch boot_mb flags lvl='x86-64-v1' cc mod_ver
  virt="$(detect_virt)"
  arch="$(uname -m)"
  boot_mb="$(df -Pm /boot 2>/dev/null | awk 'NR==2 {print $4}')" || boot_mb=0
  cc="$(sysctl_get net.ipv4.tcp_congestion_control)"
  mod_ver="$(modinfo -F version tcp_bbr 2>/dev/null || printf 'built-in/unknown')"
  flags="$(awk -F': ' '/^flags/ {print $2; exit}' /proc/cpuinfo 2>/dev/null || true)"
  if [[ $flags == *avx2* && $flags == *bmi2* && $flags == *fma* ]]; then
    lvl='x86-64-v3'
  elif [[ $flags == *sse4_2* && $flags == *popcnt* ]]; then
    lvl='x86-64-v2'
  fi

  ui_kv "Architecture" "${arch} (${lvl})"
  ui_kv "Virtualization" "$virt"
  ui_kv "/boot free" "${boot_mb:-?} MB"
  ui_kv "Live CC / BBR" "${cc} (${mod_ver})"

  local ok=1
  if [[ $arch != x86_64 ]]; then
    printf '%sBLOCKER:%s XanMod requires x86_64 (found %s).\n' "$C_ERR" "$C_RESET" "$arch"
    ok=0
  fi
  case "$virt" in
    lxc | lxc-libvirt | openvz | docker | podman)
      printf '%sBLOCKER:%s container (%s) shares host kernel â€” cannot boot a custom kernel.\n' "$C_ERR" "$C_RESET" "$virt"
      ok=0
      ;;
  esac
  if [[ $boot_mb =~ ^[0-9]+$ ]] && ((boot_mb < 250)); then
    printf '%sWARN:%s /boot has only %s MB free (recommend >= 250 MB).\n' "$C_WARN" "$C_RESET" "$boot_mb"
    ok=0
  fi
  ((ok)) && printf '\n%sHost is compatible with XanMod (%s).%s\n' "$C_OK" "$lvl" "$C_RESET"
  return 0
}

# tools_disk_cleaner â€” safely inspect and reclaim disk space (logs, apt, docker).
certs_check() {
  has_cmd openssl || return 2
  local cert found=0 bad=0 end_ts now_ts days
  now_ts="$(date +%s)"
  shopt -s nullglob
  local -a certs=(
    /etc/letsencrypt/live/*/fullchain.pem
    /var/lib/marzban/certs/*.pem /var/lib/marzban/certs/*.crt
    /opt/pg-node/certs/*.pem /opt/pg-node/certs/*.crt
    /root/cert/*.pem /root/cert/*.crt
  )
  shopt -u nullglob
  for cert in "${certs[@]}"; do
    [[ -r $cert ]] || continue
    found=1
    end_ts="$(openssl x509 -in "$cert" -enddate -noout 2>/dev/null | cut -d= -f2)" || continue
    end_ts="$(date -d "$end_ts" +%s 2>/dev/null)" || continue
    days=$(((end_ts - now_ts) / 86400))
    if ((days < 7)); then
      bad=1
      log_warn "TLS certificate ${cert} expires in ${days} day(s)."
    fi
  done
  ((found)) || return 2
  ((bad)) && return 3
  return 0
}

# tools_port_audit â€” cross-reference listening proxy ports with active UFW.
tools_port_audit() {
  ui_section "Proxy port reachability audit"
  local port blocked=''
  if has_cmd ufw && ufw status 2>/dev/null | grep -q '^Status: active'; then
    while IFS= read -r port; do
      [[ $port =~ ^[0-9]+$ ]] || continue
      if ! ufw status 2>/dev/null | grep -qE "^${port}(/| )"; then
        blocked+="${port} "
      fi
    done < <(listening_service_ports)
    if [[ -n $blocked ]]; then
      printf '%sWarning:%s listening port(s) without an explicit UFW allow rule: %s\n' \
        "$C_WARN" "$C_RESET" "$blocked"
      return 3
    fi
    printf '%sOK:%s all listening service ports are permitted in UFW.\n' "$C_OK" "$C_RESET"
  else
    printf 'UFW is inactive or not installed â€” no local UFW port blocks.\n'
  fi
  return 0
}

# tools_cc_benchmark â€” live A/B micro-benchmark across available CC + qdisc pairs,
# restoring original kernel settings on exit or SIGINT.
