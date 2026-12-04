#!/usr/bin/env bats
# ==============================================================================
# OKnav Test Suite - common.inc.sh Unit Tests
# ==============================================================================
# Tests for shared utilities in common.inc.sh
#
# Run: bats tests/common.bats
# ==============================================================================

load test_helper

# ==============================================================================
# Variable Export Tests
# ==============================================================================

@test "VERSION is defined and not empty" {
  run bash -c 'export SCRIPT_NAME=test; source '"${PROJECT_DIR}"'/common.inc.sh; echo "$VERSION"'
  [[ -n "$output" ]]
}

@test "VERSION matches expected format (semver)" {
  run bash -c 'export SCRIPT_NAME=test; source '"${PROJECT_DIR}"'/common.inc.sh; echo "$VERSION"'
  [[ "$output" =~ ^[0-9]+\.[0-9]+\.[0-9]+$ ]]
}

@test "TEMP_DIR is defined" {
  run bash -c 'export SCRIPT_NAME=test; source '"${PROJECT_DIR}"'/common.inc.sh; echo "$TEMP_DIR"'
  [[ -n "$output" ]]
}

@test "TEMP_DIR is a valid directory path" {
  run bash -c 'export SCRIPT_NAME=test; source '"${PROJECT_DIR}"'/common.inc.sh; echo "$TEMP_DIR"'
  # Either XDG_RUNTIME_DIR or /tmp
  [[ "$output" == /tmp || "$output" =~ ^/run/user/ ]]
}

# sudo and cron leave XDG_RUNTIME_DIR unset. /run/user/UID may still exist
# then, but it belongs to some login session, and systemd removes it when that
# session ends: temp files there can vanish mid-run.
@test "TEMP_DIR is /tmp when XDG_RUNTIME_DIR is unset, even if /run/user/UID exists" {
  run env -u XDG_RUNTIME_DIR bash -c 'export SCRIPT_NAME=test; source '"${PROJECT_DIR}"'/common.inc.sh; echo "$TEMP_DIR"'
  [[ "$status" -eq 0 ]]
  [[ "$output" == /tmp ]]
}

@test "TEMP_DIR is /tmp when XDG_RUNTIME_DIR is empty" {
  XDG_RUNTIME_DIR='' run bash -c 'export SCRIPT_NAME=test; source '"${PROJECT_DIR}"'/common.inc.sh; echo "$TEMP_DIR"'
  [[ "$status" -eq 0 ]]
  [[ "$output" == /tmp ]]
}

@test "TEMP_DIR is XDG_RUNTIME_DIR when it is set and writable" {
  mkdir -p "${TEST_TEMP_DIR}/run"
  XDG_RUNTIME_DIR="${TEST_TEMP_DIR}/run" run bash -c 'export SCRIPT_NAME=test; source '"${PROJECT_DIR}"'/common.inc.sh; echo "$TEMP_DIR"'
  [[ "$status" -eq 0 ]]
  [[ "$output" == "${TEST_TEMP_DIR}/run" ]]
}

@test "TEMP_DIR is /tmp when XDG_RUNTIME_DIR does not exist" {
  XDG_RUNTIME_DIR="${TEST_TEMP_DIR}/missing" run bash -c 'export SCRIPT_NAME=test; source '"${PROJECT_DIR}"'/common.inc.sh; echo "$TEMP_DIR"'
  [[ "$status" -eq 0 ]]
  [[ "$output" == /tmp ]]
}

@test "HOSTNAME is captured from system" {
  run bash -c 'export SCRIPT_NAME=test; source '"${PROJECT_DIR}"'/common.inc.sh; echo "$HOSTNAME"'
  [[ -n "$output" ]]
  # Should match actual hostname
  [[ "$output" == "$(hostname)" ]]
}

@test "DEBUG defaults to 0" {
  run bash -c 'export SCRIPT_NAME=test; source '"${PROJECT_DIR}"'/common.inc.sh; echo "$DEBUG"'
  [[ "$output" == "0" ]]
}

# ==============================================================================
# error() Function Tests
# ==============================================================================

@test "error() outputs to stderr" {
  source_common
  run bash -c 'source '"${PROJECT_DIR}"'/common.inc.sh; error "test message" 2>&1'
  assert_output_contains "test message"
}

@test "error() includes SCRIPT_NAME prefix" {
  export SCRIPT_NAME="mytest"
  source_common
  run bash -c 'export SCRIPT_NAME=mytest; source '"${PROJECT_DIR}"'/common.inc.sh; error "test message" 2>&1'
  assert_output_contains "mytest:"
}

@test "error() includes error icon" {
  source_common
  run bash -c 'source '"${PROJECT_DIR}"'/common.inc.sh; error "test message" 2>&1'
  assert_output_contains "✗"
}

# ==============================================================================
# warn() Function Tests
# ==============================================================================

@test "warn() outputs to stderr" {
  source_common
  run bash -c 'source '"${PROJECT_DIR}"'/common.inc.sh; warn "warning message" 2>&1'
  assert_output_contains "warning message"
}

@test "warn() includes warning icon" {
  source_common
  run bash -c 'source '"${PROJECT_DIR}"'/common.inc.sh; warn "warning message" 2>&1'
  assert_output_contains "▲"
}

# ==============================================================================
# debug() Function Tests
# ==============================================================================

@test "debug() is silent when DEBUG=0" {
  run bash -c 'export SCRIPT_NAME=test DEBUG=0; source '"${PROJECT_DIR}"'/common.inc.sh; debug "debug message" 2>&1'
  [[ -z "$output" ]]
}

@test "debug() outputs when DEBUG=1" {
  run bash -c 'export SCRIPT_NAME=test; source '"${PROJECT_DIR}"'/common.inc.sh; DEBUG=1; debug "debug message" 2>&1'
  assert_output_contains "debug message"
}

@test "debug() includes 'DEBUG:' label when enabled" {
  run bash -c 'export SCRIPT_NAME=test; source '"${PROJECT_DIR}"'/common.inc.sh; DEBUG=1; debug "debug message" 2>&1'
  assert_output_contains "DEBUG:"
}

# ==============================================================================
# die() Function Tests
# ==============================================================================

@test "die() exits with specified code" {
  source_common
  run bash -c 'source '"${PROJECT_DIR}"'/common.inc.sh; die 42'
  ((status == 42))
}

@test "die() exits with code 1 by default" {
  source_common
  run bash -c 'source '"${PROJECT_DIR}"'/common.inc.sh; die'
  ((status == 1))
}

@test "die() prints error message to stderr" {
  source_common
  run bash -c 'source '"${PROJECT_DIR}"'/common.inc.sh; die 1 "fatal error" 2>&1'
  assert_output_contains "fatal error"
}

@test "die() with only exit code prints nothing" {
  source_common
  run bash -c 'source '"${PROJECT_DIR}"'/common.inc.sh; die 0 2>&1'
  [[ -z "$output" ]]
}

# ==============================================================================
# VERBOSE / DEBUG Gating Tests
# ==============================================================================
# common.inc.sh:73 declares VERBOSE=1 DEBUG=0 by default. info/success/vecho/warn
# require VERBOSE=1; debug requires DEBUG=1 independently. error always outputs.

@test "info() is silent when VERBOSE=0" {
  run bash -c 'export SCRIPT_NAME=test; source '"${PROJECT_DIR}"'/common.inc.sh; VERBOSE=0; info "hello" 2>&1'
  [[ -z "$output" ]]
}

@test "info() outputs to stderr when VERBOSE=1 (default)" {
  run bash -c 'export SCRIPT_NAME=test; source '"${PROJECT_DIR}"'/common.inc.sh; info "hello info" 2>&1'
  assert_output_contains "hello info"
  assert_output_contains "◉"
}

@test "success() is silent when VERBOSE=0" {
  run bash -c 'export SCRIPT_NAME=test; source '"${PROJECT_DIR}"'/common.inc.sh; VERBOSE=0; success "ok" 2>&1'
  [[ -z "$output" ]]
}

@test "success() outputs when VERBOSE=1 with check icon" {
  run bash -c 'export SCRIPT_NAME=test; source '"${PROJECT_DIR}"'/common.inc.sh; success "all good" 2>&1'
  assert_output_contains "all good"
  assert_output_contains "✓"
}

@test "noarg() returns 22 with a message instead of exiting the caller's shell" {
  # A library function must not exit the shell that sourced it (BCS0407);
  # under the scripts' set -e, a bare noarg call still ends them with 22
  run bash -c 'export SCRIPT_NAME=test; source '"${PROJECT_DIR}"'/common.inc.sh
    noarg -t || echo "returned $?"
    noarg -t 30 && echo "has value"'
  assert_output_contains "Option '-t' requires an argument"
  assert_output_contains "returned 22"
  assert_output_contains "has value"
}

@test "vecho() is silent when VERBOSE=0" {
  run bash -c 'export SCRIPT_NAME=test; source '"${PROJECT_DIR}"'/common.inc.sh; VERBOSE=0; vecho "verbose msg"'
  [[ -z "$output" ]]
}

@test "vecho() writes to stderr, not stdout, when VERBOSE=1" {
  # A status message on stdout would be captured as data by $(cmd) (BCS0702)
  run bash -c 'export SCRIPT_NAME=test; source '"${PROJECT_DIR}"'/common.inc.sh; vecho "verbose msg" 2>/dev/null'
  [[ -z "$output" ]]
  run bash -c 'export SCRIPT_NAME=test; source '"${PROJECT_DIR}"'/common.inc.sh; vecho "verbose msg" 2>&1 >/dev/null'
  assert_output_contains "verbose msg"
}

@test "warn() outputs even when VERBOSE=0 (no gate)" {
  # warn() is intentionally ungated in common.inc.sh:101 — warnings always
  # surface regardless of VERBOSE. This pin documents that current behaviour.
  run bash -c 'export SCRIPT_NAME=test; source '"${PROJECT_DIR}"'/common.inc.sh; VERBOSE=0; warn "warn msg" 2>&1'
  assert_output_contains "warn msg"
}

@test "error() outputs even when VERBOSE=0" {
  run bash -c 'export SCRIPT_NAME=test; source '"${PROJECT_DIR}"'/common.inc.sh; VERBOSE=0; error "err msg" 2>&1'
  assert_output_contains "err msg"
}

@test "debug() with DEBUG=1 VERBOSE=0 still outputs (independent gate)" {
  run bash -c 'export SCRIPT_NAME=test; source '"${PROJECT_DIR}"'/common.inc.sh; VERBOSE=0; DEBUG=1; debug "dbg msg" 2>&1'
  assert_output_contains "dbg msg"
  assert_output_contains "DEBUG:"
}

@test "debug() with DEBUG=0 VERBOSE=1 stays silent" {
  run bash -c 'export SCRIPT_NAME=test; source '"${PROJECT_DIR}"'/common.inc.sh; VERBOSE=1; DEBUG=0; debug "dbg" 2>&1'
  [[ -z "$output" ]]
}

# ==============================================================================
# remblanks() Function Tests
# ==============================================================================

@test "remblanks() removes blank lines from stdin" {
  source_common
  run bash -c 'source '"${PROJECT_DIR}"'/common.inc.sh; echo -e "line1\n\nline2" | remblanks'
  [[ "${lines[0]}" == "line1" ]]
  [[ "${lines[1]}" == "line2" ]]
  ((${#lines[@]} == 2))
}

@test "remblanks() removes comment lines from stdin" {
  source_common
  run bash -c 'source '"${PROJECT_DIR}"'/common.inc.sh; echo -e "line1\n# comment\nline2" | remblanks'
  [[ "${lines[0]}" == "line1" ]]
  [[ "${lines[1]}" == "line2" ]]
  ((${#lines[@]} == 2))
}

@test "remblanks() removes lines with only whitespace" {
  source_common
  run bash -c 'source '"${PROJECT_DIR}"'/common.inc.sh; echo -e "line1\n   \nline2" | remblanks'
  [[ "${lines[0]}" == "line1" ]]
  [[ "${lines[1]}" == "line2" ]]
  ((${#lines[@]} == 2))
}

@test "remblanks() removes indented comments" {
  source_common
  run bash -c 'source '"${PROJECT_DIR}"'/common.inc.sh; echo -e "line1\n  # indented comment\nline2" | remblanks'
  [[ "${lines[0]}" == "line1" ]]
  [[ "${lines[1]}" == "line2" ]]
  ((${#lines[@]} == 2))
}

@test "remblanks() processes arguments instead of stdin" {
  source_common
  run bash -c 'source '"${PROJECT_DIR}"'/common.inc.sh; remblanks "content line"'
  assert_output_contains "content line"
}

@test "remblanks() handles mixed content correctly" {
  source_common
  input=$'server1\n# excluded\n\nserver2\n  # also excluded\nserver3'
  run bash -c 'source '"${PROJECT_DIR}"'/common.inc.sh; echo '"'$input'"' | remblanks'
  ((${#lines[@]} == 3))
  [[ "${lines[0]}" == "server1" ]]
  [[ "${lines[1]}" == "server2" ]]
  [[ "${lines[2]}" == "server3" ]]
}

# ==============================================================================
# Library contract: sourcing has no side effects on the caller
# ==============================================================================

@test "sourcing the library leaves the caller's shell options alone" {
  run bash -c 'set +eu +o pipefail; shopt -u inherit_errexit
    export SCRIPT_NAME=test
    source '"${PROJECT_DIR}"'/common.inc.sh
    [[ $- != *e* && $- != *u* ]] && ! shopt -qo pipefail && ! shopt -q inherit_errexit && echo CLEAN'
  [[ "$output" == CLEAN ]]
}

@test "sourcing the library runs no hostname command (the caller captures it)" {
  export MOCK_LOG
  cat > "${MOCK_BIN}/hostname" <<EOF
#!/bin/bash
echo "HOSTNAME_CALL: \$*" >> "$MOCK_LOG"
echo mockhost
EOF
  chmod +x "${MOCK_BIN}/hostname"
  run bash -c 'export SCRIPT_NAME=test; source '"${PROJECT_DIR}"'/common.inc.sh'
  ((status == 0))
  assert_mock_not_called "HOSTNAME_CALL"
}

#fin
