# shellcheck shell=bash
# ============================================================================
# 99-main.sh — CLI argument parsing and the program entrypoint.
# This file MUST be last in the build order (see build.sh SOURCES).
# ============================================================================

usage() {
  cat <<EOF
${ST_NAME} v${ST_VERSION} — Linux server optimization toolkit
${ST_REPO_URL}

Usage: server-tools.sh [OPTIONS]   (installed: st [OPTIONS])

Actions (no action starts the interactive menu):
  --status              Print the full system status report and exit
  go                    One key: detect, optimize, show health — no questions
                        (accepts --users / --qdisc / --dns / --profile)
  isp SUB [LIST]        Iran ISP blocker: status | live | check IP | scope all|443,8443 | block mci,mtn | unblock mtn | allow CIDR | unallow CIDR | set LIST | all | none | update
                        live = connections per ISP now (add --watch, --interval N, --port 443,8443)
  setup APP             Install a panel/node with its official installer:
                        pg-node | marzban-node | xui | 3xui | status (--sha256 HEX pins the installer)
  isp-restore           Reload the Iran ISP blocker from its saved settings (boot unit)
  repair                Make sure every setting comes back after a reboot (re-enable units)
  boost                 Re-apply proxy priority to running services/containers
                        (also run at boot by a oneshot unit)
  --auto                Non-interactive optimize: base layer + detected profile
  --dry-run             Show the plan and exact sysctl diff, apply NOTHING
  --verify              Check whether everything applied is still in effect
  advise                Analyze live kernel counters and suggest tuning
  diff FILE             Compare this host's config against an exported file
  --report              Print + save a plain-text support report
  --rollback            Revert the latest recorded run and exit
  --rollback-original   Restore the state from before ServerTools ever ran
  --install             Install as the 'st' command (/usr/local/bin/st)
  --config-export [FILE]  Write the portable settings (profile, qdisc, DNS, ISP blocker...)
  --config-import FILE    Validate and merge such a file into this server (applies nothing)
  --update              Self-update from the latest GitHub release (SHA-256 verified;
                        --allow-unverified installs even when it cannot be checked)

Options for --auto and --dry-run:
  --profile NAME        general | vpn-node | wireguard | bridge | panel | accounting | full
  --tier T              Capacity tier: S | M | L | XL (default: by RAM)
  --users N             Expected concurrent users — sizes conntrack from the
                        real user count instead of RAM (with a RAM warning)
  --qdisc NAME          Queue discipline paired with BBR: fq | fq_codel | cake
                        (default fq_codel; cake = best fairness for many users)
  --anti-flood          Enable SYN-flood / connection-flood kernel hardening
  --dns VALUE           Provider (cloudflare|google|quad9|opendns|shecan|
                        electro|begzar) or custom "primary,secondary"
  --no-swap             Skip the swap step
  --no-limits           Skip the nofile limits step
  --no-extras           Skip the journald/NTP step
  --no-perf             Skip the CPU/NIC performance step (RPS, governor, THP)
  --no-priority         Skip the proxy priority step (nice / OOM shield / CPU weight)

General options:
  --json                Machine-readable output (--verify)
  --no-color            Disable colored output (NO_COLOR env also honoured)
  --debug               Verbose logging to console and log file
  -v, --version         Print version and exit
  -h, --help            Show this help

Exit codes:
  0  everything succeeded    1  at least one step failed
  2  usage error             3  applied, but with warnings / drift found

Example (fleet provisioning):
  st --auto --profile vpn-node --users 10000 --dns cloudflare
  st --verify --json    # nightly drift check from your own automation
EOF
}

_need_value() { # _need_value OPTION VALUE
  if [[ -z ${2:-} ]]; then
    printf 'Missing value for %s\n' "$1" >&2
    exit 2
  fi
}

main() {
  local action="menu" tuning_opts='' ST_SETUP_APP='status' ST_CONFIG_ARG=''
  while (($# > 0)); do
    case "$1" in
      -v | --version)
        printf '%s %s\n' "$ST_NAME" "$ST_VERSION"
        return 0
        ;;
      -h | --help)
        usage
        return 0
        ;;
      --status) action="status" ;;
      --rollback) action="rollback" ;;
      --rollback-original) action="rollback_original" ;;
      --auto) action="auto" ;;
      go | --go) action="go" ;;
      boost | --boost) action="boost" ;;
      repair | --repair) action="repair" ;;
      isp-restore) action="isp_restore" ;;
      setup)
        action="setup"
        if [[ -n ${2:-} && $2 != -* ]]; then
          ST_SETUP_APP="$2"
          shift
        fi
        ;;
      isp)
        action="isp"
        if [[ -n ${2:-} && $2 != -* ]]; then
          ST_ISP_SUB="$2"
          shift
        fi
        if [[ -n ${2:-} && $2 != -* ]]; then
          ST_ISP_LIST="$2"
          shift
        fi
        ;;
      --config-export)
        action="config_export"
        if [[ -n ${2:-} && $2 != -* ]]; then
          ST_CONFIG_ARG="$2"
          shift
        fi
        ;;
      --config-import)
        action="config_import"
        _need_value "$1" "${2:-}"
        shift
        ST_CONFIG_ARG="$1"
        ;;
      --dry-run) action="dryrun" ;;
      --verify | --doctor) action="verify" ;;
      advise | --advise) action="advise" ;;
      diff | --diff)
        action="diff"
        _need_value "$1" "${2:-}"
        shift
        ST_CONFIG_ARG="$1"
        ;;
      --report) action="report" ;;
      --install) action="install" ;;
      --update) action="update" ;;
      --profile)
        _need_value "$1" "${2:-}"
        shift
        ST_AUTO_PROFILE="$1"
        tuning_opts='yes'
        ;;
      --tier)
        _need_value "$1" "${2:-}"
        shift
        ST_AUTO_TIER="${1^^}"
        tuning_opts='yes'
        ;;
      --users)
        _need_value "$1" "${2:-}"
        shift
        ST_AUTO_USERS="$1"
        tuning_opts='yes'
        ;;
      --dns)
        _need_value "$1" "${2:-}"
        shift
        ST_AUTO_DNS="$1"
        tuning_opts='yes'
        ;;
      --qdisc)
        _need_value "$1" "${2:-}"
        shift
        ST_AUTO_QDISC="${1,,}"
        case "$ST_AUTO_QDISC" in
          fq | fq_codel | cake) ;;
          *) die "Invalid --qdisc '$1' (fq|fq_codel|cake)." ;;
        esac
        tuning_opts='yes'
        ;;
      --no-swap)
        ST_AUTO_SWAP=0
        tuning_opts='yes'
        ;;
      --no-limits)
        ST_AUTO_LIMITS=0
        tuning_opts='yes'
        ;;
      --no-extras)
        ST_AUTO_EXTRAS=0
        tuning_opts='yes'
        ;;
      --no-priority)
        ST_AUTO_PRIO=0
        tuning_opts='yes'
        ;;
      --no-perf)
        ST_AUTO_PERF=0
        tuning_opts='yes'
        ;;
      --anti-flood)
        ST_ANTI_FLOOD=1
        tuning_opts='yes'
        ;;
      --allow-unverified) ST_ALLOW_UNVERIFIED=1 ;;
      --sha256)
        _need_value "$1" "${2:-}"
        shift
        if [[ ! $1 =~ ^[0-9a-fA-F]{64}$ ]]; then
          printf 'Invalid --sha256 (64 hex characters expected)\n' >&2
          exit 2
        fi
        ST_APP_SHA256="$1"
        ;;
      -w | --watch) ST_LIVE_WATCH=1 ;;
      --interval)
        _need_value "$1" "${2:-}"
        shift
        if [[ ! $1 =~ ^[0-9]+$ ]] || (($1 < 1 || $1 > 3600)); then
          printf 'Invalid --interval %s (1-3600 seconds)\n' "$1" >&2
          exit 2
        fi
        ST_LIVE_INTERVAL="$1"
        ;;
      --port)
        _need_value "$1" "${2:-}"
        shift
        ST_LIVE_PORTS="$1"
        ;;
      --json) ST_OPT_JSON=1 ;;
      --no-color) ST_OPT_NO_COLOR=1 ;;
      --debug) ST_OPT_DEBUG=1 ;;
      *)
        printf 'Unknown option: %s\n\n' "$1" >&2
        usage >&2
        exit 2
        ;;
    esac
    shift
  done

  # Tuning options only mean something for a non-interactive run; silently
  # ignoring them would hide a typo in a provisioning script.
  if [[ -n $tuning_opts && $action != auto && $action != go && $action != dryrun ]]; then
    printf 'Options like --profile/--tier/--users/--dns require --auto, go or --dry-run.\n' >&2
    exit 2
  fi

  ui_detect_terminal
  require_root
  log_init
  state_init
  config_load
  log_info "${ST_NAME} v${ST_VERSION} started (run ${ST_RUN_ID}, action=${action})"

  case "$action" in
    status)
      ST_OPT_BATCH=1
      detect_stack
      show_status
      ;;
    rollback)
      ST_OPT_BATCH=1
      rollback_latest
      ;;
    rollback_original)
      ST_OPT_BATCH=1
      rollback_original
      ;;
    auto)
      ST_OPT_BATCH=1
      auto_optimize
      ;;
    isp)
      ST_OPT_BATCH=1
      isp_cli "$ST_ISP_SUB" "$ST_ISP_LIST" || st_escalate_exit $?
      ;;
    config_export)
      ST_OPT_BATCH=1
      config_export "$ST_CONFIG_ARG"
      ;;
    config_import)
      ST_OPT_BATCH=1
      config_import "$ST_CONFIG_ARG"
      ;;
    setup)
      ST_OPT_BATCH=1
      app_cli "$ST_SETUP_APP" || st_escalate_exit $?
      ;;
    isp_restore)
      ST_OPT_BATCH=1
      isp_restore || st_escalate_exit $?
      ;;
    repair)
      ST_OPT_BATCH=1
      persist_repair || st_escalate_exit $?
      ;;
    boost)
      ST_OPT_BATCH=1
      priority_boot || st_escalate_exit $?
      ;;
    go)
      ST_OPT_BATCH=1
      go_optimize
      ;;
    dryrun)
      ST_OPT_BATCH=1
      ST_DRY_RUN=1
      dry_run_optimize
      ;;
    verify)
      ST_OPT_BATCH=1
      detect_stack
      doctor_run || st_escalate_exit $?
      ;;
    advise)
      ST_OPT_BATCH=1
      doctor_advise
      ;;
    diff)
      ST_OPT_BATCH=1
      config_diff "$ST_CONFIG_ARG" || st_escalate_exit $?
      ;;
    report)
      ST_OPT_BATCH=1
      detect_stack
      tools_report
      ;;
    install)
      ST_OPT_BATCH=1
      st_self_install || st_escalate_exit 1
      ;;
    update)
      ST_OPT_BATCH=1
      st_self_update || st_escalate_exit 1
      ;;
    menu)
      main_menu
      ;;
  esac

  # The work is done; from here we only report and return the computed status.
  # ST_EXIT_CODE deliberately carries 1 (a step failed) or 3 (warning/drift),
  # so the ERR trap must be cleared first — otherwise this very `return` looks
  # to it like an unhandled failure and prints a spurious ERROR on every run
  # that ends in a warning (which is almost every real run).
  trap - ERR
  log_info "${ST_NAME} finished (run ${ST_RUN_ID}, exit=${ST_EXIT_CODE})"
  return "$ST_EXIT_CODE"
}

# ST_SOURCE_ONLY=1 loads the functions without running anything (tests/unit.sh).
if [[ ${ST_SOURCE_ONLY:-0} != 1 ]]; then
  main "$@"
fi
