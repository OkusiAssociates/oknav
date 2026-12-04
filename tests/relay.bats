#!/usr/bin/env bats
# ==============================================================================
# OKnav Test Suite - Relay Failover Tests
# ==============================================================================
# Tests for ok_master's relay failover logic.
#
# ok_master invokes /usr/bin/ssh by absolute path; the test copies call the
# mock ssh instead (see copy_script), except where a test runs the real ssh
# to localhost on purpose. These tests verify:
#   1. get_relay() priority resolution (--relay > OKNAV_RELAY > conf file)
#   2. Debug output (-D) shows the resolved RELAY value
#   3. --no-relay disables relay regardless of other settings
#   4. OKNAV_RELAY=none disables relay
#   5. The relay is tried only when the connection fails, never after a
#      command ran (real ssh to localhost; skipped where unavailable)
#
# Run: bats tests/relay.bats
# ==============================================================================

load test_helper

# Helper: invoke ok_master via symlink with debug output, hosts.conf in place,
# and an optional pre-set environment. Returns whatever ok_master prints to
# stderr (debug output is on stderr).
run_relay_debug() {
  local symlink_name="$1"
  shift

  create_server_symlinks "$TEST_TEMP_DIR" "$symlink_name"
  create_hosts_conf "$TEST_TEMP_DIR" "server0.test.local  ${symlink_name}"
  create_mock_ssh || return 1

  cd "$TEST_TEMP_DIR" || return 1
  # -D prints the connection parameters; the test copy then runs the mock ssh
  # (copy_script points it at MOCK_BIN), so nothing connects
  run "./${symlink_name}" -D "$@"
}

# ==============================================================================
# Default Behavior (no relay configured)
# ==============================================================================

@test "no relay configured shows RELAY = <none> in debug output" {
  # setup points OKNAV_CONF_DIR at an empty directory: no relay.conf
  unset OKNAV_RELAY
  run_relay_debug ok0 uptime
  assert_output_contains 'RELAY   = <none>'
}

# ==============================================================================
# relay.conf in OKNAV_CONF_DIR (default /etc/oknav)
# ==============================================================================

# Helper: write relay.conf lines into the test's OKNAV_CONF_DIR
write_relay_conf() {
  mkdir -p -- "$OKNAV_CONF_DIR"
  printf '%s\n' "$@" > "${OKNAV_CONF_DIR}/relay.conf"
}

@test "relay.conf in OKNAV_CONF_DIR sets RELAY, skipping comments and blanks" {
  unset OKNAV_RELAY
  write_relay_conf '# relay for WG outages' '' 'relay-file.example.com  trailing words'
  run_relay_debug ok0 uptime
  assert_output_contains 'RELAY   = relay-file.example.com'
}

@test "--relay and OKNAV_RELAY both beat relay.conf" {
  write_relay_conf 'relay-file.example.com'
  export OKNAV_RELAY=env-relay.example.com
  run_relay_debug ok0 uptime
  assert_output_contains 'RELAY   = env-relay.example.com'
  run_relay_debug ok0 --relay flag-relay.example.com uptime
  assert_output_contains 'RELAY   = flag-relay.example.com'
}

@test "a malformed relay in relay.conf exits 22 before any ssh" {
  unset OKNAV_RELAY
  write_relay_conf 'relay.example.com;touch-pwned'
  create_server_symlinks "$TEST_TEMP_DIR" ok0
  create_hosts_conf "$TEST_TEMP_DIR" "server0.test.local  ok0"
  create_mock_ssh
  cd "$TEST_TEMP_DIR" || return 1
  run ./ok0 uptime
  ((status == 22))
  assert_output_contains 'Invalid relay host'
  assert_mock_not_called SSH_CALL
}

# ==============================================================================
# --relay / -R Flag
# ==============================================================================

@test "--relay flag is shown in debug output" {
  unset OKNAV_RELAY
  run_relay_debug ok0 --relay relay.example.com uptime
  assert_output_contains 'RELAY   = relay.example.com'
}

@test "-R short flag sets RELAY in debug output" {
  unset OKNAV_RELAY
  run_relay_debug ok0 -R relay.example.com uptime
  assert_output_contains 'RELAY   = relay.example.com'
}

@test "--relay flag overrides OKNAV_RELAY env" {
  export OKNAV_RELAY=env-relay.example.com
  run_relay_debug ok0 --relay flag-relay.example.com uptime
  assert_output_contains 'RELAY   = flag-relay.example.com'
  unset OKNAV_RELAY
}

# ==============================================================================
# OKNAV_RELAY Environment Variable
# ==============================================================================

@test "OKNAV_RELAY env sets RELAY in debug output" {
  export OKNAV_RELAY=env-relay.example.com
  run_relay_debug ok0 uptime
  assert_output_contains 'RELAY   = env-relay.example.com'
  unset OKNAV_RELAY
}

@test "OKNAV_RELAY=none disables relay (RELAY = <none>)" {
  export OKNAV_RELAY=none
  run_relay_debug ok0 uptime
  assert_output_contains 'RELAY   = <none>'
  unset OKNAV_RELAY
}

# ==============================================================================
# --no-relay Flag
# ==============================================================================

@test "--no-relay shows RELAY = <disabled> in debug output" {
  unset OKNAV_RELAY
  run_relay_debug ok0 --no-relay uptime
  assert_output_contains 'RELAY   = <disabled>'
}

@test "--no-relay overrides --relay flag" {
  unset OKNAV_RELAY
  run_relay_debug ok0 --relay relay.example.com --no-relay uptime
  assert_output_contains 'RELAY   = <disabled>'
}

@test "--no-relay overrides OKNAV_RELAY env" {
  export OKNAV_RELAY=env-relay.example.com
  run_relay_debug ok0 --no-relay uptime
  assert_output_contains 'RELAY   = <disabled>'
  unset OKNAV_RELAY
}

# ==============================================================================
# Option Parsing
# ==============================================================================

@test "--relay without argument exits with code 22" {
  create_server_symlinks "$TEST_TEMP_DIR" ok0
  create_hosts_conf "$TEST_TEMP_DIR" "server0.test.local  ok0"
  cd "$TEST_TEMP_DIR" || return 1
  run ./ok0 --relay
  ((status == 22))
}

@test "-R without argument exits with code 22" {
  create_server_symlinks "$TEST_TEMP_DIR" ok0
  create_hosts_conf "$TEST_TEMP_DIR" "server0.test.local  ok0"
  cd "$TEST_TEMP_DIR" || return 1
  run ./ok0 -R
  ((status == 22))
}

# ==============================================================================
# Help Text
# ==============================================================================

@test "ok_master --help mentions --relay option" {
  create_server_symlinks "$TEST_TEMP_DIR" ok0
  create_hosts_conf "$TEST_TEMP_DIR" "server0.test.local  ok0"
  cd "$TEST_TEMP_DIR" || return 1
  run ./ok0 --help
  ((status == 0))
  assert_output_contains "--relay"
  assert_output_contains "--no-relay"
}

@test "ok_master --help documents OKNAV_RELAY priority" {
  create_server_symlinks "$TEST_TEMP_DIR" ok0
  create_hosts_conf "$TEST_TEMP_DIR" "server0.test.local  ok0"
  cd "$TEST_TEMP_DIR" || return 1
  run ./ok0 --help
  ((status == 0))
  assert_output_contains "OKNAV_RELAY"
}

# ==============================================================================
# Relay Only When The Connection Fails
# ==============================================================================
# ssh exits 255 both when it cannot connect and when an established session
# ends badly. Only the first may be retried through the relay; retrying the
# second runs the command twice. These tests need the real ssh, so they talk
# to localhost only, hand ssh straight to /usr/bin/ssh (see run_with_relay),
# and skip when key-based ssh to localhost is not set up. A relay of
# relay.invalid fails fast; a relay of localhost works.

# Helper: skip unless key-based ssh to localhost works without prompting
require_localhost_ssh() {
  /usr/bin/ssh -o BatchMode=yes -o ConnectTimeout=3 localhost true 2>/dev/null \
    || skip 'needs key-based ssh to localhost'
}

# Helper: run ok0 (resolving to TARGET) through RELAY. Temp files go to a
# private XDG_RUNTIME_DIR, so a test can check that none are left behind.
run_with_relay() {
  local target="$1" relay="$2"
  shift 2
  create_server_symlinks "$TEST_TEMP_DIR" ok0
  create_hosts_conf "$TEST_TEMP_DIR" "${target}  ok0"
  # Replace the guard: these tests run the real ssh, deliberately
  printf '#!/bin/bash\nexec /usr/bin/ssh "$@"\n' > "${MOCK_BIN}/ssh"
  export XDG_RUNTIME_DIR="${TEST_TEMP_DIR}/run"
  mkdir -p "$XDG_RUNTIME_DIR"
  cd "$TEST_TEMP_DIR" || return 1
  run ./ok0 --relay "$relay" "$@"
}

@test "remote exit 255 after connecting is not relayed" {
  require_localhost_ssh
  run_with_relay localhost relay.invalid 'exit 255'
  ((status == 255))
  assert_output_not_contains 'relaying via'
}

@test "remote command killed by a signal is not relayed" {
  require_localhost_ssh
  run_with_relay localhost relay.invalid 'kill -TERM $$'
  ((status == 255))
  assert_output_not_contains 'relaying via'
}

@test "a command ending with 255 runs once even when the relay works" {
  require_localhost_ssh
  local ran="${TEST_TEMP_DIR}/ran"
  run_with_relay localhost localhost "echo run >> $(printf %q "$ran"); exit 255"
  ((status == 255))
  (($(wc -l < "$ran") == 1))
}

@test "a connection that fails is still relayed" {
  require_localhost_ssh
  run_with_relay nonexistent.invalid relay.invalid true
  ((status == 255))
  assert_output_contains 'relaying via relay.invalid'
}

@test "no temp directory is left behind, relayed or not" {
  require_localhost_ssh
  run_with_relay localhost relay.invalid true
  ((status == 0))
  run_with_relay localhost relay.invalid 'exit 255'
  run_with_relay nonexistent.invalid relay.invalid true
  [[ -z $(ls -A "${TEST_TEMP_DIR}/run") ]]
}

#fin
