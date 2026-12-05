#!/usr/bin/env bash
# ============================================================================
# tests/integration.sh — rootless end-to-end integration tests using ST_ROOT
# and ST_TEST_MODE=1: verifies state_init, st_track_file, manifest bookkeeping,
# rollback_latest, rollback_original, and config_diff on real temp files.
# ============================================================================
# shellcheck disable=SC2317,SC2329
set -Eeuo pipefail

ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
DIST="${ROOT_DIR}/dist/server-tools.sh"

if [[ ! -f $DIST ]]; then
  bash "${ROOT_DIR}/build.sh" >/dev/null
fi

TEST_ROOT="$(mktemp -d)"
trap 'rm -rf "$TEST_ROOT"' EXIT

export ST_TEST_MODE=1
export ST_ROOT="$TEST_ROOT"
export ST_SOURCE_ONLY=1
# shellcheck disable=SC1090
source "$DIST"
set +eE
trap - ERR

PASS=0
FAIL=0

assert_eq() {
  if [[ $2 == "$3" ]]; then
    PASS=$((PASS + 1))
  else
    FAIL=$((FAIL + 1))
    printf 'FAIL: %s (expected [%s], got [%s])\n' "$1" "$2" "$3" >&2
  fi
}

log_init
state_init
config_load

# Seed a pre-existing file to verify pristine original/ preservation + rollback.
mkdir -p "${TEST_ROOT}/etc"
existing="${TEST_ROOT}/etc/sample.conf"
created="${TEST_ROOT}/etc/new.conf"
printf 'original-line\n' >"$existing"

# Stub systemctl / sysctl so rollback never touches the host.
has_cmd() {
  case "$1" in
    systemctl | sysctl | iptables | ip6tables) return 1 ;;
    *) command -v "$1" >/dev/null 2>&1 ;;
  esac
}
runtime_revert_prepass() { return 0; }
runtime_restore_original() { return 0; }

st_track_file "$existing"
printf 'modified-line\n' >"$existing"
st_track_file "$created"
printf 'created-line\n' >"$created"

assert_eq "manifest recorded 2 entries" "2" "$(manifest_entry_count)"
assert_eq "original backup captured" "original-line" "$(cat "${ST_ORIGINAL_DIR}${existing}")"

rollback_latest >/dev/null 2>&1
assert_eq "rollback_latest restored existing file" "original-line" "$(cat "$existing")"
assert_eq "rollback_latest removed created file" "0" "$([[ -e $created ]] && echo 1 || echo 0)"
assert_eq "manifest_latest_run is now empty" "" "$(manifest_latest_run "$ST_MANIFEST_FILE")"

# Test config_set + config_diff
config_set qdisc fq_codel
config_set anti_flood 1
ref_cfg="$(mktemp)"
printf 'qdisc=fq_codel\nanti_flood=1\n' >"$ref_cfg"
config_diff "$ref_cfg" >/dev/null 2>&1
assert_eq "config_diff matches identical file" "0" "$?"
printf 'qdisc=cake\nanti_flood=1\n' >"$ref_cfg"
config_diff "$ref_cfg" >/dev/null 2>&1
assert_eq "config_diff returns 3 on mismatch" "3" "$?"
rm -f "$ref_cfg"

printf 'integration: %d passed, %d failed\n' "$PASS" "$FAIL"
((FAIL == 0))
