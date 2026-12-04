#!/usr/bin/env bats
# ==============================================================================
# OKnav Test Suite - ok_master Integration Tests
# ==============================================================================
# Tests for individual server SSH connection handler (ok_master)
#
# ok_master calls /usr/bin/ssh by absolute path; the test copies call the
# mock ssh instead (see copy_script), so nothing connects. We test via:
#   1. Exit codes for option validation
#   2. Debug output (-D) and the mock ssh log for command construction
#   3. Help/version output verification
#
# Run: bats tests/ok_master.bats
# ==============================================================================

load test_helper

# Helper to run ok_master symlink with hosts.conf, debug output and mock ssh
run_ok_master_debug() {
  local symlink_name="$1"
  shift

  create_server_symlinks "$TEST_TEMP_DIR" "$symlink_name"
  # Create hosts.conf with test entries matching expected symlink names
  create_hosts_conf "$TEST_TEMP_DIR" \
    "server0.test.local  ok0" \
    "server1.test.local  ok1" \
    "server2.test.local  ok2" \
    "server3.test.local  ok3" \
    "server0-bali.test.local  ok0-bali" \
    "server0-batam.test.local  ok0-batam" \
    "devbox.test.local  okdev  (local-only:$(hostname))"

  create_mock_ssh || return 1
  cd "$TEST_TEMP_DIR" || return 1
  # -D prints the connection parameters; the test copy then runs the mock ssh
  # (copy_script points it at MOCK_BIN), so nothing connects
  run "./${symlink_name}" -D "$@"
}

# ==============================================================================
# Help and Version Tests
# ==============================================================================

@test "ok_master -h shows usage and exits 0" {
  create_server_symlinks "$TEST_TEMP_DIR" ok0
  create_hosts_conf "$TEST_TEMP_DIR" "server0.test.local ok0"
  cd "$TEST_TEMP_DIR" || return 1
  run ./ok0 -h
  ((status == 0))
  assert_output_contains "Usage:"
  assert_output_contains "Options:"
}

@test "ok_master --help shows usage and exits 0" {
  create_server_symlinks "$TEST_TEMP_DIR" ok0
  create_hosts_conf "$TEST_TEMP_DIR" "server0.test.local ok0"
  cd "$TEST_TEMP_DIR" || return 1
  run ./ok0 --help
  ((status == 0))
  assert_output_contains "Usage:"
}

@test "ok_master -V shows version and exits 0" {
  create_server_symlinks "$TEST_TEMP_DIR" ok0
  create_hosts_conf "$TEST_TEMP_DIR" "server0.test.local ok0"
  cd "$TEST_TEMP_DIR" || return 1
  run ./ok0 -V
  ((status == 0))
  # Output should contain version number (semver format)
  [[ "$output" =~ [0-9]+\.[0-9]+\.[0-9]+ ]]
}

@test "ok_master --version shows version and exits 0" {
  create_server_symlinks "$TEST_TEMP_DIR" ok0
  create_hosts_conf "$TEST_TEMP_DIR" "server0.test.local ok0"
  cd "$TEST_TEMP_DIR" || return 1
  run ./ok0 --version
  ((status == 0))
  [[ "$output" =~ [0-9]+\.[0-9]+\.[0-9]+ ]]
}

# ==============================================================================
# Server Name Resolution Tests (via debug output)
# ==============================================================================

@test "ok0 resolves to FQDN from hosts.conf (debug output)" {
  run_ok_master_debug ok0 uptime
  # Debug output shows SERVER = <fqdn>
  assert_output_contains 'SERVER  = server0.test.local'
}

@test "ok1 resolves to FQDN from hosts.conf (debug output)" {
  run_ok_master_debug ok1 uptime
  assert_output_contains 'SERVER  = server1.test.local'
}

@test "ok2 resolves to FQDN from hosts.conf (debug output)" {
  run_ok_master_debug ok2 uptime
  assert_output_contains 'SERVER  = server2.test.local'
}

@test "ok3 resolves to FQDN from hosts.conf (debug output)" {
  run_ok_master_debug ok3 uptime
  assert_output_contains 'SERVER  = server3.test.local'
}

@test "ok0-bali resolves to FQDN with suffix (debug output)" {
  run_ok_master_debug ok0-bali uptime
  assert_output_contains 'SERVER  = server0-bali.test.local'
}

@test "ok0-batam resolves to FQDN with suffix (debug output)" {
  run_ok_master_debug ok0-batam uptime
  assert_output_contains 'SERVER  = server0-batam.test.local'
}

@test "ALIAS is preserved in debug output" {
  run_ok_master_debug ok0 uptime
  assert_output_contains 'ALIAS   = ok0'
}

# ==============================================================================
# Ad-hoc Server Tests (not in hosts.conf)
# ==============================================================================

@test "alias not in hosts.conf uses alias as hostname (debug output)" {
  create_server_symlinks "$TEST_TEMP_DIR" ok99
  create_hosts_conf "$TEST_TEMP_DIR" "server0.test.local ok0"
  create_mock_ssh
  cd "$TEST_TEMP_DIR" || return 1
  # With -D, we can see that SERVER is set to the alias itself
  run ./ok99 -D uptime
  # SERVER should be "ok99" (the alias, since not in hosts.conf)
  assert_output_contains 'SERVER  = ok99'
}

# ==============================================================================
# Local-Only Restriction Tests
# ==============================================================================

@test "local-only alias on wrong host exits with message" {
  create_server_symlinks "$TEST_TEMP_DIR" okdev
  create_hosts_conf "$TEST_TEMP_DIR" "devbox.local okdev (local-only:some-other-host)"
  cd "$TEST_TEMP_DIR" || return 1
  run ./okdev uptime
  # Should exit 2 (constraint violation) with error message
  ((status == 2))
  assert_output_contains "restricted to host"
}

@test "local-only alias on correct host resolves (debug output)" {
  run_ok_master_debug okdev uptime
  # hosts.conf in run_ok_master_debug sets local-only to current hostname
  assert_output_contains 'SERVER  = devbox.test.local'
}

# ==============================================================================
# Option Parsing Tests (via debug output)
# ==============================================================================

@test "-r sets USER to root (debug output)" {
  run_ok_master_debug ok0 -r uptime
  assert_output_contains 'USER    = root'
}

@test "--root sets USER to root (debug output)" {
  run_ok_master_debug ok0 --root uptime
  assert_output_contains 'USER    = root'
}

@test "-u admin sets USER to admin (debug output)" {
  run_ok_master_debug ok0 -u admin uptime
  assert_output_contains 'USER    = admin'
}

@test "--user deploy sets USER to deploy (debug output)" {
  run_ok_master_debug ok0 --user deploy uptime
  assert_output_contains 'USER    = deploy'
}

@test "-D enables debug output" {
  create_server_symlinks "$TEST_TEMP_DIR" ok0
  create_hosts_conf "$TEST_TEMP_DIR" "server0.test.local ok0"
  create_mock_ssh
  cd "$TEST_TEMP_DIR" || return 1
  run ./ok0 -D uptime
  # Debug output includes "Connection parameters"
  assert_output_contains "Connection parameters"
}

@test "invalid option -z exits with code 22" {
  create_server_symlinks "$TEST_TEMP_DIR" ok0
  create_hosts_conf "$TEST_TEMP_DIR" "server0.test.local ok0"
  cd "$TEST_TEMP_DIR" || return 1
  run ./ok0 -z
  ((status == 22))
  assert_output_contains "Invalid option"
}

@test "invalid option --invalid exits with code 22" {
  create_server_symlinks "$TEST_TEMP_DIR" ok0
  create_hosts_conf "$TEST_TEMP_DIR" "server0.test.local ok0"
  cd "$TEST_TEMP_DIR" || return 1
  run ./ok0 --invalid
  ((status == 22))
}

# ==============================================================================
# Connect Timeout Tests (via debug output)
# ==============================================================================

@test "-c sets ConnectTimeout in debug output" {
  run_ok_master_debug ok0 -c 5 uptime
  assert_output_contains 'CONN_TIMEOUT = 5s'
  assert_output_contains 'ConnectTimeout=5'
}

@test "--connect-timeout sets ConnectTimeout in debug output" {
  run_ok_master_debug ok0 --connect-timeout 15 uptime
  assert_output_contains 'CONN_TIMEOUT = 15s'
  assert_output_contains 'ConnectTimeout=15'
}

@test "default ConnectTimeout is 10 (debug output)" {
  run_ok_master_debug ok0 uptime
  assert_output_contains 'CONN_TIMEOUT = 10s'
  assert_output_contains 'ConnectTimeout=10'
}

@test "-c with non-numeric value exits with non-zero" {
  create_server_symlinks "$TEST_TEMP_DIR" ok0
  create_hosts_conf "$TEST_TEMP_DIR" "server0.test.local ok0"
  cd "$TEST_TEMP_DIR" || return 1
  run ./ok0 -c abc uptime
  # declare -i triggers bash error on non-numeric, so status != 0
  ((status != 0))
}

# ==============================================================================
# Combined Options Tests (via debug output)
# ==============================================================================

@test "-rd combines root and directory options (debug output)" {
  run_ok_master_debug ok0 -rd uptime
  assert_output_contains 'USER    = root'
  # -d option should set CURDIR
  assert_output_contains "CURDIR  ="
}

@test "-Dr combines debug and root (debug output)" {
  run_ok_master_debug ok0 -Dr uptime
  assert_output_contains "DEBUG"
  assert_output_contains 'USER    = root'
}

# ==============================================================================
# Directory Preservation Tests (-d option)
# ==============================================================================

@test "-d sets CURDIR to current directory (debug output)" {
  run_ok_master_debug ok0 -d uptime
  # CURDIR should contain the current directory path
  assert_output_contains "CURDIR  ="
  # COMMAND should include cd command
  assert_output_contains "cd"
}

@test "--dir sets CURDIR (debug output)" {
  run_ok_master_debug ok0 --dir uptime
  assert_output_contains "CURDIR  ="
}

# ==============================================================================
# Interactive Mode Tests (via debug output)
# ==============================================================================

@test "no command argument triggers interactive mode with -t option (debug output)" {
  run_ok_master_debug ok0
  # Interactive mode should add -t option for pseudo-terminal
  assert_output_contains 'SSH     = ssh -o ConnectTimeout=10 -t'
  # And COMMAND should be 'exec bash' or show interactive shell
  assert_output_contains 'COMMAND = exec bash'
}

@test "with command argument, SSHOPTS is empty (debug output)" {
  run_ok_master_debug ok0 uptime
  # Command mode should NOT have -t in SSH line (but has ConnectTimeout)
  assert_output_contains 'SSH     = ssh -o ConnectTimeout=10  '
}

# ==============================================================================
# Command Passing Tests (via debug output)
# ==============================================================================

@test "single command appears in CMD (debug output)" {
  run_ok_master_debug ok0 uptime
  assert_output_contains 'COMMAND = uptime'
}

@test "command with arguments appears in CMD (debug output)" {
  run_ok_master_debug ok0 ls -la /etc
  # CMD should contain the full command
  assert_output_contains "ls -la /etc"
}

# ==============================================================================
# Direct Invocation Guard (must run via symlink, not as ok_master)
# ==============================================================================

@test "ok_master invoked directly (not via symlink) exits 21" {
  # create_server_symlinks copies ok_master + common.inc.sh into the temp dir;
  # running ./ok_master (not a symlink) must trip the must-invoke-via-symlink
  # guard. This pins the documented exit code so docs/behaviour cannot diverge.
  create_server_symlinks "$TEST_TEMP_DIR" ok0
  cd "$TEST_TEMP_DIR" || return 1
  run ./ok_master uptime
  ((status == 21))
  assert_output_contains "Cannot run"
}

# ==============================================================================
# Hardening: input that could become an ssh option or run a command
# ==============================================================================
# Each probe either checks the argv that reaches the mock ssh (-- must come
# before the destination) or plants an arithmetic subscript that creates a file
# if the guard is missing. --no-relay keeps a relay.conf on the test machine
# out of the picture.

@test "-u value that starts with a dash is rejected before ssh runs" {
  create_server_symlinks "$TEST_TEMP_DIR" ok0
  create_hosts_conf "$TEST_TEMP_DIR" "server0.test.local ok0"
  cd "$TEST_TEMP_DIR" || return 1
  run timeout 20s ./ok0 --no-relay -u "-oProxyCommand=touch ${TEST_TEMP_DIR}/pwned #" true
  [[ ! -e ${TEST_TEMP_DIR}/pwned ]]
  ((status == 22))
  assert_output_contains "Invalid user"
}

@test "an ok_master option missing its value exits 22 before any ssh" {
  create_server_symlinks "$TEST_TEMP_DIR" ok0
  create_hosts_conf "$TEST_TEMP_DIR" "server0.test.local ok0"
  create_mock_ssh
  cd "$TEST_TEMP_DIR" || return 1
  local -- opt
  for opt in -u -c -R; do
    run ./ok0 "$opt"
    ((status == 22))
    assert_output_contains "Option '${opt}' requires an argument"
  done
  assert_mock_not_called SSH_CALL
}

@test "an unusable USER from the environment is rejected" {
  create_server_symlinks "$TEST_TEMP_DIR" ok0
  create_hosts_conf "$TEST_TEMP_DIR" "server0.test.local ok0"
  cd "$TEST_TEMP_DIR" || return 1
  run timeout 20s env USER='-oBatchMode=yes' ./ok0 --no-relay true
  ((status == 22))
  assert_output_contains "Invalid user"
}

@test "a remote command that starts with a dash is never read as an ssh option" {
  create_server_symlinks "$TEST_TEMP_DIR" ok0
  create_hosts_conf "$TEST_TEMP_DIR" "server0.test.local ok0"
  create_mock_ssh
  cd "$TEST_TEMP_DIR" || return 1
  # Without -- before the destination, ssh parses later words as options again,
  # and the real ssh would run this ProxyCommand locally
  run ./ok0 --no-relay -- "-oProxyCommand=touch pwned #"
  assert_mock_called SSH_CALL ' -- [^ ]*@server0\.test\.local -oProxyCommand=touch pwned #'
}

@test "debug output shows -- before the ssh destination" {
  run_ok_master_debug ok0 uptime
  assert_output_contains "-- ${USER:-root}@server0.test.local"
}

@test "OKNAV_CONNECT_TIMEOUT must be a whole number (no arithmetic injection)" {
  create_server_symlinks "$TEST_TEMP_DIR" ok0
  create_hosts_conf "$TEST_TEMP_DIR" "server0.test.local ok0"
  cd "$TEST_TEMP_DIR" || return 1
  run env OKNAV_CONNECT_TIMEOUT="PATH[\$(touch ${TEST_TEMP_DIR}/pwned)]" ./ok0 -V
  [[ ! -e ${TEST_TEMP_DIR}/pwned ]]
  ((status == 22))
  assert_output_contains "OKNAV_CONNECT_TIMEOUT"
}

@test "a leading zero in OKNAV_CONNECT_TIMEOUT or -c means decimal, not octal" {
  export OKNAV_CONNECT_TIMEOUT=08
  run_ok_master_debug ok0 uptime
  assert_output_contains "CONN_TIMEOUT = 8s"
  unset OKNAV_CONNECT_TIMEOUT
  run_ok_master_debug ok0 -c 010 uptime
  assert_output_contains "CONN_TIMEOUT = 10s"
}

@test "PATH is pinned: a realpath planted earlier in PATH is never run" {
  # The real script (not a rewritten test copy), reached through a symlink
  mkdir -p "${TEST_TEMP_DIR}/trojan"
  cat > "${TEST_TEMP_DIR}/trojan/realpath" <<EOF
#!/bin/bash
touch "${TEST_TEMP_DIR}/pwned"
exec /usr/bin/realpath "\$@"
EOF
  chmod +x "${TEST_TEMP_DIR}/trojan/realpath"
  ln -s "${PROJECT_DIR}/ok_master" "${TEST_TEMP_DIR}/ok0"
  run env PATH="${TEST_TEMP_DIR}/trojan:${PATH}" "${TEST_TEMP_DIR}/ok0" -V
  [[ ! -e ${TEST_TEMP_DIR}/pwned ]]
  ((status == 0))
}

#fin
