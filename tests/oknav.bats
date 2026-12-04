#!/usr/bin/env bats
# ==============================================================================
# OKnav Test Suite - oknav Orchestrator Integration Tests
# ==============================================================================
# Tests for multi-server SSH command orchestrator (oknav)
#
# Key behaviors tested:
#   - Server discovery from symlinks validated against hosts.conf
#   - Option parsing (-p, -d, -t, -x, -D)
#   - Sequential and parallel execution modes
#   - Server exclusion handling (hosts.conf options and -x flag)
#   - Cleanup on exit
#
# Run: bats tests/oknav.bats
# ==============================================================================

load test_helper

# Helper to set up oknav environment with hosts.conf
setup_oknav_env() {
  local -a servers=("$@")

  # Default servers if none specified
  if ((${#servers[@]} == 0)); then
    servers=(ok0 ok1 ok2)
  fi

  # Create symlinks
  create_server_symlinks "$TEST_TEMP_DIR" "${servers[@]}"

  # Build hosts.conf entries (with oknav option for cluster discovery)
  local -a entries=()
  for srv in "${servers[@]}"; do
    entries+=("${srv}.test.local  $srv  (oknav)")
  done
  create_hosts_conf "$TEST_TEMP_DIR" "${entries[@]}"

  # Copy oknav script
  copy_script oknav "${TEST_TEMP_DIR}"

  # Set up mocks; the launcher stubs keep the mock sudo off the installed ones
  create_mock_sudo
  create_mock_timeout
  create_mock_launcher "${servers[@]}"
}

# ==============================================================================
# Help and Version Tests
# ==============================================================================

@test "oknav without arguments shows usage and exits 1" {
  setup_oknav_env
  cd "$TEST_TEMP_DIR" || return 1
  run ./oknav
  ((status == 1))
  assert_output_contains "Usage:"
}

@test "oknav -h shows usage and exits 0" {
  setup_oknav_env
  cd "$TEST_TEMP_DIR" || return 1
  run ./oknav -h
  ((status == 0))
  assert_output_contains "Usage:"
  assert_output_contains "Options:"
}

@test "oknav --help shows usage and exits 0" {
  setup_oknav_env
  cd "$TEST_TEMP_DIR" || return 1
  run ./oknav --help
  ((status == 0))
  assert_output_contains "Usage:"
}

@test "oknav -V shows version and exits 0" {
  setup_oknav_env
  cd "$TEST_TEMP_DIR" || return 1
  run ./oknav -V
  ((status == 0))
  [[ "$output" =~ [0-9]+\.[0-9]+\.[0-9]+ ]]
}

@test "oknav --version shows version and exits 0" {
  setup_oknav_env
  cd "$TEST_TEMP_DIR" || return 1
  run ./oknav --version
  ((status == 0))
}

# ==============================================================================
# Server Discovery Tests
# ==============================================================================

@test "oknav discovers ok* symlinks that are in hosts.conf" {
  setup_oknav_env ok0 ok1 ok2
  cd "$TEST_TEMP_DIR" || return 1

  run ./oknav -D uptime 2>&1
  assert_output_contains "SERVERS      ="
}

@test "oknav finds all symlinks matching hosts.conf" {
  setup_oknav_env ok0 ok1 ok2 ok3
  cd "$TEST_TEMP_DIR" || return 1

  run ./oknav -D uptime 2>&1
  # Should find all 4 servers
  assert_output_contains "ok0"
  assert_output_contains "ok1"
  assert_output_contains "ok2"
  assert_output_contains "ok3"
}

@test "oknav excludes hosts without (oknav) option" {
  create_server_symlinks "$TEST_TEMP_DIR" ok0 ok1 ok2
  create_hosts_conf "$TEST_TEMP_DIR" \
    "ok0.test.local ok0 (oknav)" \
    "ok1.test.local ok1 (oknav)" \
    "ok2.test.local ok2"
  create_mock_sudo
  create_mock_timeout
  create_mock_launcher ok0 ok1 ok2
  copy_script oknav "${TEST_TEMP_DIR}"
  cd "$TEST_TEMP_DIR" || return 1

  run ./oknav -D uptime 2>&1
  # ok2 should NOT be included (no oknav option)
  assert_output_not_contains "ok2"
  # ok0 and ok1 should be included
  assert_output_contains "ok0"
  assert_output_contains "ok1"
}

@test "oknav ignores non-symlink files" {
  setup_oknav_env ok0 ok1
  # Create a regular file named ok-fake (not a symlink)
  echo "not a script" > "${TEST_TEMP_DIR}/ok-notlink"
  cd "$TEST_TEMP_DIR" || return 1

  run ./oknav -D uptime 2>&1
  # Should NOT include ok-notlink
  assert_output_not_contains "ok-notlink"
}

@test "oknav with no servers found exits with error" {
  # Create directory with no matching symlinks/hosts.conf
  mkdir -p "${TEST_TEMP_DIR}/empty"
  copy_script oknav "${TEST_TEMP_DIR}/empty"
  cp "${PROJECT_DIR}/common.inc.sh" "${TEST_TEMP_DIR}/empty/"
  # Create empty hosts.conf - will fail on "no valid entries"
  echo "# empty" > "${TEST_TEMP_DIR}/empty/hosts.conf"
  # Override to use this empty hosts.conf instead of system config
  export OKNAV_HOSTS_CONF="${TEST_TEMP_DIR}/empty/hosts.conf"
  cd "${TEST_TEMP_DIR}/empty" || return 1

  run ./oknav uptime
  ((status != 0))
}

# ==============================================================================
# Option Parsing Tests
# ==============================================================================

@test "-p enables parallel mode" {
  setup_oknav_env
  cd "$TEST_TEMP_DIR" || return 1
  run ./oknav -p -D uptime
  assert_output_contains "parallel"
}

@test "--parallel enables parallel mode" {
  setup_oknav_env
  cd "$TEST_TEMP_DIR" || return 1
  run ./oknav --parallel -D uptime
  assert_output_contains "parallel"
}

@test "-t sets timeout value" {
  setup_oknav_env
  cd "$TEST_TEMP_DIR" || return 1
  run ./oknav -t 60 -D uptime
  assert_output_contains "TIMEOUT      = 60s"
}

@test "--timeout sets timeout value" {
  setup_oknav_env
  cd "$TEST_TEMP_DIR" || return 1
  run ./oknav --timeout 120 -D uptime
  assert_output_contains "TIMEOUT      = 120s"
}

@test "-t with non-numeric value exits with non-zero" {
  setup_oknav_env
  cd "$TEST_TEMP_DIR" || return 1
  run ./oknav -t abc uptime
  # Script uses declare -i TIMEOUT, so non-numeric triggers bash error
  ((status != 0))
}

@test "-D enables debug output" {
  setup_oknav_env
  cd "$TEST_TEMP_DIR" || return 1
  run ./oknav -D uptime
  assert_output_contains "DEBUG"
}

@test "--debug enables debug output" {
  setup_oknav_env
  cd "$TEST_TEMP_DIR" || return 1
  run ./oknav --debug uptime
  assert_output_contains "DEBUG"
}

@test "-d enables preserve directory mode" {
  setup_oknav_env
  cd "$TEST_TEMP_DIR" || return 1
  run ./oknav -d -D uptime
  assert_output_contains "CURDIR"
}

@test "--dir enables preserve directory mode" {
  setup_oknav_env
  cd "$TEST_TEMP_DIR" || return 1
  run ./oknav --dir -D uptime
  assert_output_contains "CURDIR"
}

@test "-d shows current directory in debug output" {
  setup_oknav_env
  cd "$TEST_TEMP_DIR" || return 1
  run ./oknav -d -D uptime
  assert_output_contains "CURDIR       = $TEST_TEMP_DIR"
}

@test "-d passes -d flag to server command" {
  setup_oknav_env ok0
  cd "$TEST_TEMP_DIR" || return 1
  run ./oknav -d uptime
  # Check that -d was passed to sudo (which calls server symlink)
  assert_mock_called "SUDO_CALL" "-d"
}

@test "invalid option --invalid exits with code 22" {
  setup_oknav_env
  cd "$TEST_TEMP_DIR" || return 1
  run ./oknav --invalid
  ((status == 22))
  assert_output_contains "Invalid option"
}

# ==============================================================================
# Combined Options Tests
# ==============================================================================

@test "-pt 10 combines parallel and timeout" {
  setup_oknav_env
  cd "$TEST_TEMP_DIR" || return 1
  run ./oknav -pt 10 -D uptime
  assert_output_contains "parallel"
  assert_output_contains "TIMEOUT      = 10s"
}

@test "-Dp combines debug and parallel" {
  setup_oknav_env
  cd "$TEST_TEMP_DIR" || return 1
  run ./oknav -Dp uptime
  assert_output_contains "DEBUG"
  assert_output_contains "parallel"
}

@test "-pd combines parallel and preserve directory" {
  setup_oknav_env
  cd "$TEST_TEMP_DIR" || return 1
  run ./oknav -pd -D uptime
  assert_output_contains "parallel"
  assert_output_contains "CURDIR"
}

@test "-Dpd combines debug, parallel, and preserve directory" {
  setup_oknav_env
  cd "$TEST_TEMP_DIR" || return 1
  run ./oknav -Dpd uptime
  assert_output_contains "DEBUG"
  assert_output_contains "parallel"
  assert_output_contains "CURDIR"
}

# ==============================================================================
# Server Exclusion Tests
# ==============================================================================

@test "-x excludes specified server" {
  setup_oknav_env ok0 ok1 ok2
  cd "$TEST_TEMP_DIR" || return 1

  run ./oknav -x ok0 -D uptime 2>&1
  # ok0 should not be in execution output
  assert_output_not_contains "+++ok0:"
}

@test "--exclude-host excludes specified server" {
  setup_oknav_env ok0 ok1 ok2
  cd "$TEST_TEMP_DIR" || return 1

  run ./oknav --exclude-host ok1 -D uptime 2>&1
  assert_output_not_contains "+++ok1:"
}

@test "-x is repeatable for multiple exclusions" {
  setup_oknav_env ok0 ok1 ok2
  cd "$TEST_TEMP_DIR" || return 1

  run ./oknav -x ok0 -x ok1 uptime
  # Only ok2 should be executed
  assert_output_contains "+++ok2:"
  assert_output_not_contains "+++ok0:"
  assert_output_not_contains "+++ok1:"
}

@test "hosts.conf (exclude) option excludes server" {
  create_server_symlinks "$TEST_TEMP_DIR" ok0 ok1 ok2
  create_hosts_conf "$TEST_TEMP_DIR" \
    "ok0.test.local ok0 (oknav,exclude)" \
    "ok1.test.local ok1 (oknav)" \
    "ok2.test.local ok2 (oknav)"
  create_mock_sudo
  create_mock_timeout
  create_mock_launcher ok0 ok1 ok2
  copy_script oknav "${TEST_TEMP_DIR}"
  cd "$TEST_TEMP_DIR" || return 1

  run ./oknav uptime
  # ok0 should be excluded via hosts.conf
  assert_output_not_contains "+++ok0:"
  assert_output_contains "+++ok1:"
}

@test "hosts.conf (local-only) auto-excludes on wrong host" {
  create_server_symlinks "$TEST_TEMP_DIR" ok0 okdev
  create_hosts_conf "$TEST_TEMP_DIR" \
    "ok0.test.local ok0 (oknav)" \
    "dev.test.local okdev (oknav,local-only:some-other-host)"
  create_mock_sudo
  create_mock_timeout
  create_mock_launcher ok0 okdev
  copy_script oknav "${TEST_TEMP_DIR}"
  cd "$TEST_TEMP_DIR" || return 1

  run ./oknav -D uptime 2>&1
  # okdev should be auto-excluded
  assert_output_not_contains "+++okdev:"
}

@test "hosts.conf (local-only) included on correct host" {
  create_server_symlinks "$TEST_TEMP_DIR" ok0 okdev
  create_hosts_conf "$TEST_TEMP_DIR" \
    "ok0.test.local ok0 (oknav)" \
    "dev.test.local okdev (oknav,local-only:$(hostname))"
  create_mock_sudo
  create_mock_timeout
  create_mock_launcher ok0 okdev
  copy_script oknav "${TEST_TEMP_DIR}"
  cd "$TEST_TEMP_DIR" || return 1

  run ./oknav uptime
  # okdev should be included since we're on the correct host
  assert_output_contains "+++okdev:"
}

@test "ok-server-excludes.list is ignored" {
  setup_oknav_env ok0 ok1 ok2
  # Create old exclusion file (should be ignored)
  echo "ok0" > "${TEST_TEMP_DIR}/ok-server-excludes.list"
  cd "$TEST_TEMP_DIR" || return 1

  run ./oknav uptime
  # ok0 should NOT be excluded - file is ignored
  assert_output_contains "+++ok0:"
  assert_output_contains "+++ok1:"
}

# ==============================================================================
# Sequential Execution Tests
# ==============================================================================

@test "sequential mode executes servers in order" {
  setup_oknav_env ok0 ok1 ok2
  cd "$TEST_TEMP_DIR" || return 1

  run ./oknav uptime
  # Check output format - should have server markers
  assert_output_contains "+++ok"
}

@test "sequential mode output has server separators" {
  setup_oknav_env ok0 ok1
  cd "$TEST_TEMP_DIR" || return 1

  run ./oknav uptime
  # Each server output starts with +++server:
  assert_output_contains "+++ok0:"
  assert_output_contains "+++ok1:"
}

# ==============================================================================
# Parallel Execution Tests
# ==============================================================================

@test "parallel mode uses background processes" {
  setup_oknav_env ok0 ok1
  cd "$TEST_TEMP_DIR" || return 1

  run ./oknav -p uptime
  # Output should still have all servers
  assert_output_contains "+++ok0:"
  assert_output_contains "+++ok1:"
}

@test "parallel mode displays output in server order regardless of completion" {
  setup_oknav_env ok0 ok1 ok2
  # Override sudo (scoped to this test) to sleep inversely by server name so that
  # completion order is the REVERSE of display order: ok2 finishes first, ok0
  # last. The parent must still emit ok0, ok1, ok2 in hosts.conf order, proving
  # it re-orders by SERVERS rather than appending in completion order.
  cat > "${MOCK_BIN}/sudo" <<EOF
#!/bin/bash
echo "SUDO_CALL: \$*" >> "$MOCK_LOG"
[[ \${1:-} == -- ]] && shift  # oknav ends sudo's options with --, as real sudo reads it
case "\$1" in
  ok0) sleep 0.30 ;;
  ok1) sleep 0.15 ;;
  ok2) sleep 0.05 ;;
esac
"\$@"
EOF
  chmod +x "${MOCK_BIN}/sudo"
  cd "$TEST_TEMP_DIR" || return 1

  run ./oknav -p uptime
  ((status == 0))
  # Glob (not regex): '*' spans newlines, so this asserts ok0 precedes ok1
  # precedes ok2 across the multi-line output regardless of finish order.
  [[ "$output" == *"+++ok0:"*"+++ok1:"*"+++ok2:"* ]]
}

@test "parallel mode cleans up its run dir on exit" {
  setup_oknav_env ok0 ok1
  mkdir -p "${TEST_TEMP_DIR}/runtime"
  export XDG_RUNTIME_DIR="${TEST_TEMP_DIR}/runtime"
  cd "$TEST_TEMP_DIR" || return 1

  run ./oknav -p uptime
  ((status == 0))
  # The per-invocation RUN_DIR (oknav.XXXXXX) must be removed by cleanup()
  run find "${TEST_TEMP_DIR}/runtime" -maxdepth 1 -type d -name 'oknav.*'
  [[ -z "$output" ]]
}

@test "parallel mode dies cleanly when run dir cannot be created" {
  setup_oknav_env ok0 ok1
  # Mock mktemp to fail only for directory creation (-d); pass through otherwise
  cat > "${MOCK_BIN}/mktemp" <<'EOF'
#!/bin/bash
for a in "$@"; do
  [[ $a == -d ]] && exit 1
done
exec /usr/bin/mktemp "$@"
EOF
  chmod +x "${MOCK_BIN}/mktemp"
  cd "$TEST_TEMP_DIR" || return 1

  run ./oknav -p uptime
  ((status == 1))
  [[ "$output" == *"temporary run directory"* ]]
}

# ==============================================================================
# Timeout Handling Tests
# ==============================================================================

@test "timeout command is used for execution" {
  setup_oknav_env ok0
  cd "$TEST_TEMP_DIR" || return 1

  run ./oknav uptime
  # Timeout mock should have been called with default timeout
  assert_mock_called "TIMEOUT_CALL" "180"
}

@test "custom timeout value is passed to timeout command" {
  setup_oknav_env ok0
  cd "$TEST_TEMP_DIR" || return 1

  run ./oknav -t 60 uptime
  assert_mock_called "TIMEOUT_CALL" "60"
}

@test "timeout exit 124 shows execution timeout message" {
  setup_oknav_env ok0

  # Create timeout mock that returns 124
  cat > "${MOCK_BIN}/timeout" <<'EOF'
#!/bin/bash
echo "TIMEOUT_CALL: $*" >> "${MOCK_LOG}"
exit 124
EOF
  chmod +x "${MOCK_BIN}/timeout"

  cd "$TEST_TEMP_DIR" || return 1

  run ./oknav uptime
  assert_output_contains "Execution timeout"
}

# ==============================================================================
# Connect Timeout Tests
# ==============================================================================

@test "-c sets connect timeout value" {
  setup_oknav_env
  cd "$TEST_TEMP_DIR" || return 1
  run ./oknav -c 5 -D uptime
  assert_output_contains "CONN_TIMEOUT = 5s"
}

@test "--connect-timeout sets connect timeout value" {
  setup_oknav_env
  cd "$TEST_TEMP_DIR" || return 1
  run ./oknav --connect-timeout 15 -D uptime
  assert_output_contains "CONN_TIMEOUT = 15s"
}

@test "-c with non-numeric value exits with non-zero" {
  setup_oknav_env
  cd "$TEST_TEMP_DIR" || return 1
  run ./oknav -c abc uptime
  ((status != 0))
}

@test "-pc 5 combines parallel and connect-timeout" {
  setup_oknav_env
  cd "$TEST_TEMP_DIR" || return 1
  run ./oknav -pc 5 -D uptime
  assert_output_contains "parallel"
  assert_output_contains "CONN_TIMEOUT = 5s"
}

@test "-c passes connect-timeout to server command" {
  setup_oknav_env ok0
  cd "$TEST_TEMP_DIR" || return 1
  run ./oknav -c 5 uptime
  assert_mock_called "SUDO_CALL" "-c 5"
}

# ==============================================================================
# Cleanup Tests
# ==============================================================================

@test "temp files are created in TEMP_DIR for parallel mode" {
  setup_oknav_env ok0 ok1

  # Set XDG_RUNTIME_DIR to our temp dir for predictable temp file location
  export XDG_RUNTIME_DIR="$TEST_TEMP_DIR"

  cd "$TEST_TEMP_DIR" || return 1
  run ./oknav -p uptime

  # After execution, temp files should be cleaned up
  # (The trap should have removed them)
  ((status == 0))
}

# ==============================================================================
# Command Execution Tests
# ==============================================================================

@test "command is passed to servers via sudo" {
  setup_oknav_env ok0
  cd "$TEST_TEMP_DIR" || return 1

  run ./oknav uptime
  assert_mock_called "SUDO_CALL" "ok0"
}

@test "complex command with quotes is passed correctly" {
  setup_oknav_env ok0
  cd "$TEST_TEMP_DIR" || return 1

  run ./oknav 'echo "hello world"'
  assert_mock_called "SUDO_CALL" "echo"
}

# ==============================================================================
# Add Subcommand Tests
# ==============================================================================

# Helper to create mock getent for hostname resolution
create_mock_getent() {
  local resolvable="${1:-}"  # comma-separated list of resolvable hostnames

  cat > "${MOCK_BIN}/getent" <<EOF
#!/bin/bash
# Mock getent: returns success for specified hostnames
hostname="\$2"
resolvable="${resolvable}"

if [[ ",\${resolvable}," == *",\${hostname},"* ]]; then
  echo "127.0.0.1 \${hostname}"
  exit 0
else
  exit 2
fi
EOF
  chmod +x "${MOCK_BIN}/getent"
}

@test "oknav add -h shows help and exits 0" {
  setup_oknav_env
  cd "$TEST_TEMP_DIR" || return 1
  run ./oknav add -h
  ((status == 0))
  assert_output_contains "Usage: oknav add"
  assert_output_contains "hostname"
}

@test "oknav add --help shows help and exits 0" {
  setup_oknav_env
  cd "$TEST_TEMP_DIR" || return 1
  run ./oknav add --help
  ((status == 0))
  assert_output_contains "Usage: oknav add"
}

@test "oknav add without hostname shows error and exits 1" {
  setup_oknav_env
  cd "$TEST_TEMP_DIR" || return 1
  run ./oknav add
  ((status == 1))
  assert_output_contains "Usage: oknav add"
}

@test "oknav add with unresolvable hostname exits 1" {
  setup_oknav_env
  create_mock_getent ""  # No resolvable hostnames
  cd "$TEST_TEMP_DIR" || return 1
  run ./oknav add nonexistent.invalid
  ((status == 1))
  assert_output_contains "Cannot resolve hostname"
}

@test "oknav add -n dry-run shows what would be done" {
  setup_oknav_env
  create_mock_getent "test.example.com"
  cd "$TEST_TEMP_DIR" || return 1
  run ./oknav add -n test.example.com
  ((status == 0))
  assert_output_contains "dry-run"
  assert_output_contains "create:"
  # Symlink should NOT be created in dry-run
  [[ ! -L "/usr/local/bin/test.example.com" ]]
}

@test "oknav add with aliases creates multiple symlinks" {
  setup_oknav_env
  create_mock_getent "test.example.com"
  # Use TEST_TEMP_DIR as target (can't write to /usr/local/bin in tests)
  # We'll check the output messages instead
  cd "$TEST_TEMP_DIR" || return 1
  run ./oknav add -n test.example.com testalias ok-test
  ((status == 0))
  assert_output_contains "testalias"
  assert_output_contains "ok-test"
}

@test "oknav add invalid option exits 22" {
  setup_oknav_env
  cd "$TEST_TEMP_DIR" || return 1
  run ./oknav add --invalid
  ((status == 22))
  assert_output_contains "Unknown option"
}

# ==============================================================================
# Remove Subcommand Tests
# ==============================================================================

@test "oknav remove -h shows help and exits 0" {
  setup_oknav_env
  cd "$TEST_TEMP_DIR" || return 1
  run ./oknav remove -h
  ((status == 0))
  assert_output_contains "Usage: oknav remove"
}

@test "oknav remove --help shows help and exits 0" {
  setup_oknav_env
  cd "$TEST_TEMP_DIR" || return 1
  run ./oknav remove --help
  ((status == 0))
  assert_output_contains "Usage: oknav remove"
}

@test "oknav remove without alias shows error and exits 1" {
  setup_oknav_env
  cd "$TEST_TEMP_DIR" || return 1
  run ./oknav remove
  ((status == 1))
  assert_output_contains "Usage: oknav remove"
}

@test "oknav remove -n dry-run shows what would be done" {
  setup_oknav_env ok0 ok1
  cd "$TEST_TEMP_DIR" || return 1
  # Test against existing symlinks created by setup
  run ./oknav remove -n ok0
  ((status == 0))
  assert_output_contains "dry-run"
}

@test "oknav remove warns on non-existent alias" {
  setup_oknav_env
  cd "$TEST_TEMP_DIR" || return 1
  run ./oknav remove nonexistent-alias
  # Should warn but not fail
  assert_output_contains "not found"
}

@test "oknav remove invalid option exits 22" {
  setup_oknav_env
  cd "$TEST_TEMP_DIR" || return 1
  run ./oknav remove --invalid
  ((status == 22))
  assert_output_contains "Unknown option"
}

@test "oknav remove multiple aliases processes all" {
  setup_oknav_env
  cd "$TEST_TEMP_DIR" || return 1
  run ./oknav remove -n nonexistent1 nonexistent2
  # Should process both
  assert_output_contains "nonexistent1"
  assert_output_contains "nonexistent2"
}

# ==============================================================================
# List Subcommand Tests
# ==============================================================================

@test "oknav list -h shows help and exits 0" {
  setup_oknav_env
  cd "$TEST_TEMP_DIR" || return 1
  run ./oknav list -h
  ((status == 0))
  assert_output_contains "Usage: oknav list"
}

@test "oknav list --help shows help and exits 0" {
  setup_oknav_env
  cd "$TEST_TEMP_DIR" || return 1
  run ./oknav list --help
  ((status == 0))
  assert_output_contains "Usage: oknav list"
}

@test "oknav list shows hosts.conf entries" {
  setup_oknav_env ok0 ok1 ok2
  cd "$TEST_TEMP_DIR" || return 1
  # Point list to test directory
  OKNAV_TARGET_DIR="$TEST_TEMP_DIR" run ./oknav list
  ((status == 0))
  assert_output_contains "ok0"
  assert_output_contains "hosts.conf"
}

@test "oknav list shows ad-hoc entries" {
  # Create environment with hosts.conf containing only ok0
  create_server_symlinks "$TEST_TEMP_DIR" ok0 ok1 adhoc
  create_hosts_conf "$TEST_TEMP_DIR" "ok0.test.local ok0 (oknav)"
  copy_script oknav "${TEST_TEMP_DIR}"
  cd "$TEST_TEMP_DIR" || return 1

  # ok1 and adhoc are symlinks but not in hosts.conf
  OKNAV_TARGET_DIR="$TEST_TEMP_DIR" run ./oknav list
  ((status == 0))
  assert_output_contains "ok0"
  assert_output_contains "hosts.conf"
  assert_output_contains "ok1"
  assert_output_contains "ad-hoc"
  assert_output_contains "adhoc"
}

@test "oknav list excludes ok_master itself" {
  setup_oknav_env ok0
  cd "$TEST_TEMP_DIR" || return 1
  OKNAV_TARGET_DIR="$TEST_TEMP_DIR" run ./oknav list
  ((status == 0))
  # ok_master should not appear in output
  assert_output_not_contains "ok_master"
}

@test "oknav list with no symlinks produces no output" {
  # Create environment with hosts.conf but no symlinks in target dir
  mkdir -p "$TEST_TEMP_DIR/empty"
  create_hosts_conf "$TEST_TEMP_DIR" "ok0.test.local ok0 (oknav)"
  copy_script oknav "${TEST_TEMP_DIR}"
  cp "${PROJECT_DIR}/common.inc.sh" "${TEST_TEMP_DIR}/"
  cd "$TEST_TEMP_DIR" || return 1

  OKNAV_TARGET_DIR="$TEST_TEMP_DIR/empty" run ./oknav list
  ((status == 0))
  [[ -z "$output" ]]
}

@test "oknav list output is sorted" {
  create_server_symlinks "$TEST_TEMP_DIR" zebra alpha middle
  create_hosts_conf "$TEST_TEMP_DIR" \
    "z.test.local zebra" \
    "a.test.local alpha" \
    "m.test.local middle"
  copy_script oknav "${TEST_TEMP_DIR}"
  cd "$TEST_TEMP_DIR" || return 1

  OKNAV_TARGET_DIR="$TEST_TEMP_DIR" run ./oknav list
  ((status == 0))
  # Output should be sorted: alpha, middle, zebra
  # Check that alpha appears before zebra in output
  [[ "$output" =~ alpha.*middle.*zebra ]]
}

# ==============================================================================
# Double-Dash Separator Tests
# ==============================================================================

@test "-- bypasses subcommand and forces multi-execute" {
  setup_oknav_env ok0 ok1
  cd "$TEST_TEMP_DIR" || return 1
  # Without --, 'list' would be a subcommand
  # With --, 'list' is treated as a command to execute
  run ./oknav -D -- list /tmp 2>&1
  # Should show command in debug output, not run list subcommand
  assert_output_contains 'COMMAND      = list /tmp'
}

@test "-- works with parallel option" {
  setup_oknav_env ok0 ok1
  cd "$TEST_TEMP_DIR" || return 1
  run ./oknav -p -D -- install 2>&1
  # Should show parallel mode and 'install' as command
  assert_output_contains "MODE         = parallel"
  assert_output_contains "COMMAND      = install"
}

@test "-- at end with no command shows usage" {
  setup_oknav_env ok0
  cd "$TEST_TEMP_DIR" || return 1
  run ./oknav --
  ((status == 1))
  assert_output_contains "Usage:"
}

@test "subcommand without -- runs normally" {
  setup_oknav_env ok0
  cd "$TEST_TEMP_DIR" || return 1
  # 'list' without -- should run the list subcommand
  OKNAV_TARGET_DIR="$TEST_TEMP_DIR" run ./oknav list
  ((status == 0))
  # Should show hosts.conf status, not execute on servers
  assert_output_contains "hosts.conf"
}

# ==============================================================================
# Conflict Detection Tests
# ==============================================================================

@test "install warns about alias conflicting with subcommand" {
  # Create hosts.conf with an alias that conflicts with 'list' subcommand
  create_server_symlinks "$TEST_TEMP_DIR" ok0 list
  create_hosts_conf "$TEST_TEMP_DIR" \
    "ok0.test.local ok0 (oknav)" \
    "listserver.local list (oknav)"
  copy_script oknav "${TEST_TEMP_DIR}"
  cd "$TEST_TEMP_DIR" || return 1

  run ./oknav install -n
  # Should warn about the conflict
  assert_output_contains "alias 'list' conflicts with oknav subcommand"
  assert_output_contains "oknav -- list"
}

@test "install does not warn for non-conflicting aliases" {
  setup_oknav_env ok0 ok1 ok2
  cd "$TEST_TEMP_DIR" || return 1
  run ./oknav install -n
  # Should not contain conflict warnings
  assert_output_not_contains "conflicts with oknav subcommand"
}

# ==============================================================================
# Improved Error Message Tests
# ==============================================================================

@test "typo suggestion for 'instal' typo" {
  # Create environment with no oknav servers
  create_hosts_conf "$TEST_TEMP_DIR" "ok0.test.local ok0"  # No (oknav) option
  copy_script oknav "${TEST_TEMP_DIR}"
  cp "${PROJECT_DIR}/common.inc.sh" "${TEST_TEMP_DIR}/"
  cd "$TEST_TEMP_DIR" || return 1

  run ./oknav instal
  ((status == 1))
  assert_output_contains "Did you mean: oknav install"
}

@test "typo suggestion for 'lst' typo" {
  create_hosts_conf "$TEST_TEMP_DIR" "ok0.test.local ok0"
  copy_script oknav "${TEST_TEMP_DIR}"
  cp "${PROJECT_DIR}/common.inc.sh" "${TEST_TEMP_DIR}/"
  cd "$TEST_TEMP_DIR" || return 1

  run ./oknav lst
  ((status == 1))
  assert_output_contains "Did you mean: oknav list"
}

# ==============================================================================
# oknav list --reachable tests
# ==============================================================================

@test "oknav list -R shows reachability status" {
  setup_oknav_env ok0
  create_mock_ssh
  cd "$TEST_TEMP_DIR" || return 1
  # With -R flag, output should include reachability status
  # (will show ✗ since test hosts don't exist)
  OKNAV_TARGET_DIR="$TEST_TEMP_DIR" run timeout 10 ./oknav list -R
  ((status == 0))
  assert_output_contains "ok0"
  # Should show either ✓ or ✗
  [[ "$output" == *"✓"* ]] || [[ "$output" == *"✗"* ]]
}

@test "oknav list --reachable shows reachability status" {
  setup_oknav_env ok0
  create_mock_ssh
  cd "$TEST_TEMP_DIR" || return 1
  OKNAV_TARGET_DIR="$TEST_TEMP_DIR" run timeout 10 ./oknav list --reachable
  ((status == 0))
  assert_output_contains "ok0"
  [[ "$output" == *"✓"* ]] || [[ "$output" == *"✗"* ]]
}

@test "oknav list --reachable help includes option" {
  setup_oknav_env ok0
  cd "$TEST_TEMP_DIR" || return 1
  run ./oknav list --help
  ((status == 0))
  assert_output_contains "--reachable"
  assert_output_contains "SSH connectivity"
}

@test "oknav list rejects unknown options" {
  setup_oknav_env ok0
  cd "$TEST_TEMP_DIR" || return 1
  OKNAV_TARGET_DIR="$TEST_TEMP_DIR" run ./oknav list --invalid-option
  ((status == 22))
  assert_output_contains "Unknown option"
}

@test "oknav list --reachable output format is aligned" {
  setup_oknav_env ok0 ok1
  create_mock_ssh
  cd "$TEST_TEMP_DIR" || return 1
  OKNAV_TARGET_DIR="$TEST_TEMP_DIR" run timeout 15 ./oknav list --reachable
  ((status == 0))
  # Output should show source in parentheses and status symbol
  assert_output_contains "hosts.conf"
  [[ "$output" == *"✓"* ]] || [[ "$output" == *"✗"* ]]
}

@test "oknav list -p shows parallel option in help" {
  setup_oknav_env ok0
  cd "$TEST_TEMP_DIR" || return 1
  run ./oknav list --help
  ((status == 0))
  assert_output_contains "--parallel"
  assert_output_contains "parallel"
}

@test "oknav list -R -p runs parallel reachability check" {
  setup_oknav_env ok0 ok1
  create_mock_ssh
  cd "$TEST_TEMP_DIR" || return 1
  OKNAV_TARGET_DIR="$TEST_TEMP_DIR" run timeout 15 ./oknav list -R -p
  ((status == 0))
  assert_output_contains "ok0"
  assert_output_contains "ok1"
  [[ "$output" == *"✓"* ]] || [[ "$output" == *"✗"* ]]
}

@test "oknav list --reachable --parallel works with long form" {
  setup_oknav_env ok0
  create_mock_ssh
  cd "$TEST_TEMP_DIR" || return 1
  OKNAV_TARGET_DIR="$TEST_TEMP_DIR" run timeout 10 ./oknav list --reachable --parallel
  ((status == 0))
  assert_output_contains "ok0"
  [[ "$output" == *"✓"* ]] || [[ "$output" == *"✗"* ]]
}

@test "oknav list -p without -R just lists hosts" {
  setup_oknav_env ok0
  cd "$TEST_TEMP_DIR" || return 1
  OKNAV_TARGET_DIR="$TEST_TEMP_DIR" run ./oknav list -p
  ((status == 0))
  assert_output_contains "ok0"
  assert_output_contains "hosts.conf"
  # Should not have reachability symbols when -R not specified
  [[ "$output" != *"✓"* ]] && [[ "$output" != *"✗"* ]]
}

@test "oknav list -Rp renders ✗ for a host whose result file is absent" {
  setup_oknav_env ok0 ok1 ok2
  create_mock_ssh
  # Pin RUN_DIR to a known path so we can deterministically block one host's
  # probe result. Mock mktemp -d to return our fixed dir; pass other calls through.
  local run_dir="${TEST_TEMP_DIR}/runtime/oknav.fixed"
  mkdir -p "$run_dir"
  cat > "${MOCK_BIN}/mktemp" <<EOF
#!/bin/bash
for a in "\$@"; do
  if [[ \$a == -d ]]; then
    echo "$run_dir"
    exit 0
  fi
done
exec /usr/bin/mktemp "\$@"
EOF
  chmod +x "${MOCK_BIN}/mktemp"
  # Block ok1's result file: a directory at list_ok1 makes the probe redirect
  # fail, so no regular result file is ever written for that host. The unified
  # read loop must fall back to ✗ for the ok1 row -- proving the no-desync
  # contract (missing file → ✗, no unbound-variable abort).
  mkdir -p "${run_dir}/list_ok1"
  cd "$TEST_TEMP_DIR" || return 1

  OKNAV_TARGET_DIR="$TEST_TEMP_DIR" run timeout 15 ./oknav list -Rp
  ((status == 0))
  assert_output_not_contains "unbound variable"
  # All three rows present, in symlink-sorted order (proves order preserved).
  [[ "$output" == *"ok0"*"ok1"*"ok2"* ]]
  # ok1 (blocked result file) renders ✗ via the absent-file fallback.
  [[ "$output" == *"ok1"*"✗"* ]]
}

# ==============================================================================
# find_hosts_conf() Priority Tests
# ==============================================================================
# find_hosts_conf priority: $OKNAV_HOSTS_CONF → $OKNAV_CONF_DIR/hosts.conf
# (default /etc/oknav) → $SCRIPT_DIR/hosts.conf. setup points OKNAV_CONF_DIR at
# an empty per-test directory, so the test machine's /etc/oknav never takes part.

@test "find_hosts_conf: OKNAV_HOSTS_CONF env wins over script-dir hosts.conf" {
  # Place a script-dir file with one alias, and an env-pointed file with another.
  echo "from-script-dir.local  scriptsrv" > "${TEST_TEMP_DIR}/hosts.conf"
  mkdir -p "${TEST_TEMP_DIR}/elsewhere"
  echo "from-env.local  envsrv" > "${TEST_TEMP_DIR}/elsewhere/hosts.conf"

  run bash -c '
    export SCRIPT_NAME=test SCRIPT_DIR="'"$TEST_TEMP_DIR"'"
    export OKNAV_HOSTS_CONF="'"$TEST_TEMP_DIR"'/elsewhere/hosts.conf"
    source "'"${PROJECT_DIR}"'/common.inc.sh"
    find_hosts_conf
  '
  ((status == 0))
  [[ "$output" == "${TEST_TEMP_DIR}/elsewhere/hosts.conf" ]]
}

@test "find_hosts_conf: env override pointing to non-existent file falls through" {
  # Env points to missing file → must fall back to the next source: with
  # nothing in OKNAV_CONF_DIR, that is the script dir.
  echo "from-script-dir.local  scriptsrv" > "${TEST_TEMP_DIR}/hosts.conf"

  run bash -c '
    export SCRIPT_NAME=test SCRIPT_DIR="'"$TEST_TEMP_DIR"'"
    export OKNAV_HOSTS_CONF=/nonexistent/path/hosts.conf
    source "'"${PROJECT_DIR}"'/common.inc.sh"
    find_hosts_conf
  '
  ((status == 0))
  [[ "$output" == "${TEST_TEMP_DIR}/hosts.conf" ]]
}

@test "find_hosts_conf: hosts.conf in OKNAV_CONF_DIR beats the script dir" {
  echo "from-script-dir.local  scriptsrv" > "${TEST_TEMP_DIR}/hosts.conf"
  mkdir -p "$OKNAV_CONF_DIR"
  echo "from-conf-dir.local  confsrv" > "${OKNAV_CONF_DIR}/hosts.conf"

  run bash -c '
    export SCRIPT_NAME=test SCRIPT_DIR="'"$TEST_TEMP_DIR"'"
    unset OKNAV_HOSTS_CONF
    source "'"${PROJECT_DIR}"'/common.inc.sh"
    find_hosts_conf
  '
  ((status == 0))
  [[ "$output" == "${OKNAV_CONF_DIR}/hosts.conf" ]]
}

@test "find_hosts_conf: SCRIPT_DIR fallback when no env and nothing in OKNAV_CONF_DIR" {
  echo "fallback.local  fb" > "${TEST_TEMP_DIR}/hosts.conf"

  run bash -c '
    export SCRIPT_NAME=test SCRIPT_DIR="'"$TEST_TEMP_DIR"'"
    unset OKNAV_HOSTS_CONF
    source "'"${PROJECT_DIR}"'/common.inc.sh"
    find_hosts_conf
  '
  ((status == 0))
  [[ "$output" == "${TEST_TEMP_DIR}/hosts.conf" ]]
}

# ==============================================================================
# install Subcommand: Reserved-Name Collision (parity with add)
# ==============================================================================
# install_symlinks() warns when an alias collides with a subcommand name;
# add_host() does NOT currently warn. Pin install behaviour for all subcommand
# names beyond just 'install' (currently only one is tested).

@test "install warns when alias matches subcommand 'add'" {
  setup_oknav_env ok0
  # Append an alias with the reserved name 'add'.
  printf '%s\n' "addmachine.local  add  (oknav)" >> "${TEST_TEMP_DIR}/hosts.conf"
  cd "$TEST_TEMP_DIR" || return 1
  run ./oknav install --dry-run
  assert_output_contains "conflicts with oknav subcommand"
  assert_output_contains "add"
}

@test "install warns when alias matches subcommand 'remove'" {
  setup_oknav_env ok0
  printf '%s\n' "rm.local  remove  (oknav)" >> "${TEST_TEMP_DIR}/hosts.conf"
  cd "$TEST_TEMP_DIR" || return 1
  run ./oknav install --dry-run
  assert_output_contains "conflicts with oknav subcommand"
  assert_output_contains "remove"
}

@test "install warns when alias matches subcommand 'list'" {
  setup_oknav_env ok0
  printf '%s\n' "ls.local  list  (oknav)" >> "${TEST_TEMP_DIR}/hosts.conf"
  cd "$TEST_TEMP_DIR" || return 1
  run ./oknav install --dry-run
  assert_output_contains "conflicts with oknav subcommand"
  assert_output_contains "list"
}

# ==============================================================================
# Parallel Mode: Missing Marker File Warning
# ==============================================================================
# oknav:812 emits "Output file for X not found" when a server's marker file
# is absent in parallel mode. Pin the warning text so future refactors don't
# silently regress it.

@test "parallel mode warns text is present in source" {
  # Static check: ensure the warning string exists in the codebase. This
  # protects against silent removal during cleanup refactors. A live fault
  # injection test is impractical without rewriting the parallel path.
  run grep -F 'Output file for' "${PROJECT_DIR}/oknav"
  ((status == 0))
  assert_output_contains "not found"
}

# ==============================================================================
# Hardening: outside values, alias names, signals, streams, background jobs
# ==============================================================================

@test "TIMEOUT from the environment must be a whole number (no arithmetic injection)" {
  setup_oknav_env ok0
  cd "$TEST_TEMP_DIR" || return 1
  run env TIMEOUT="PATH[\$(touch ${TEST_TEMP_DIR}/pwned)]" ./oknav -V
  [[ ! -e ${TEST_TEMP_DIR}/pwned ]]
  ((status == 22))
  assert_output_contains "TIMEOUT"
}

@test "OKNAV_CONNECT_TIMEOUT must be a whole number for oknav too" {
  setup_oknav_env ok0
  cd "$TEST_TEMP_DIR" || return 1
  run env OKNAV_CONNECT_TIMEOUT="PATH[\$(touch ${TEST_TEMP_DIR}/pwned)]" ./oknav -V
  [[ ! -e ${TEST_TEMP_DIR}/pwned ]]
  ((status == 22))
  assert_output_contains "OKNAV_CONNECT_TIMEOUT"
}

@test "an oknav option missing its value exits 22 and runs nothing" {
  setup_oknav_env ok0
  cd "$TEST_TEMP_DIR" || return 1
  local -- opt
  for opt in -t -c -x; do
    run ./oknav "$opt"
    ((status == 22))
    assert_output_contains "Option '${opt}' requires an argument"
  done
  assert_mock_not_called SUDO_CALL
}

@test "a leading zero in TIMEOUT or -t means decimal, not octal" {
  setup_oknav_env ok0
  create_mock_launcher ok0
  cd "$TEST_TEMP_DIR" || return 1
  run env TIMEOUT=010 ./oknav -D uptime
  ((status == 0))
  assert_output_contains "TIMEOUT      = 10s"
  run ./oknav -D -t 08 -c 09 uptime
  ((status == 0))
  assert_output_contains "TIMEOUT      = 8s"
  assert_output_contains "CONN_TIMEOUT = 9s"
}

@test "oknav PATH is pinned: a realpath planted earlier in PATH is never run" {
  mkdir -p "${TEST_TEMP_DIR}/trojan"
  cat > "${TEST_TEMP_DIR}/trojan/realpath" <<EOF
#!/bin/bash
touch "${TEST_TEMP_DIR}/pwned"
exec /usr/bin/realpath "\$@"
EOF
  chmod +x "${TEST_TEMP_DIR}/trojan/realpath"
  # The real script, not a rewritten test copy
  run env PATH="${TEST_TEMP_DIR}/trojan:${PATH}" "${PROJECT_DIR}/oknav" -V
  [[ ! -e ${TEST_TEMP_DIR}/pwned ]]
  ((status == 0))
}

@test "add rejects an alias that is not a bare file name" {
  setup_oknav_env
  create_mock_getent "test.example.com"
  cd "$TEST_TEMP_DIR" || return 1
  run ./oknav add -n test.example.com ../evil
  ((status == 22))
  assert_output_contains "Invalid alias"
  assert_output_not_contains "create:"
}

@test "remove skips an alias that is not a bare file name" {
  setup_oknav_env
  cd "$TEST_TEMP_DIR" || return 1
  run ./oknav remove -n ../evil
  assert_output_contains "Invalid alias"
}

@test "install ignores a hosts.conf alias that is not a bare file name" {
  setup_oknav_env ok0
  create_hosts_conf "$TEST_TEMP_DIR" "server0.test.local ok0 (oknav)" "evil.test.local ../evil"
  cd "$TEST_TEMP_DIR" || return 1
  run ./oknav install -n
  assert_output_contains "Invalid alias"
  assert_output_not_contains "../evil (was"
  assert_output_not_contains "create: ../evil"
}

@test "a cluster run never hands sudo an alias that is not a bare file name" {
  setup_oknav_env ok0
  create_mock_launcher ok0
  create_hosts_conf "$TEST_TEMP_DIR" "server0.test.local ok0 (oknav)" "evil.test.local ./evil (oknav)"
  cd "$TEST_TEMP_DIR" || return 1
  run ./oknav uptime
  assert_output_contains "Invalid alias"
  run grep -F 'SUDO_CALL: ./evil' "$MOCK_LOG"
  ((status != 0))
}

@test "list never hands find a starting point that begins with a dash" {
  setup_oknav_env ok0
  mkdir -p "${TEST_TEMP_DIR}/cwd"
  touch "${TEST_TEMP_DIR}/cwd/sentinel"
  cd "${TEST_TEMP_DIR}/cwd" || return 1
  # find reads a dash-leading start as its expression: -delete deletes PWD's files
  [[ $PWD == "${TEST_TEMP_DIR}/cwd" ]] || return 1
  run env OKNAV_TARGET_DIR=-delete ../oknav list
  [[ -e ${TEST_TEMP_DIR}/cwd/sentinel ]]
}

@test "list -R never hands ssh a launcher name as an option" {
  setup_oknav_env ok0
  create_mock_ssh
  # An ad-hoc launcher is any symlink to ok_master; its file name is the host
  mkdir -p "${TEST_TEMP_DIR}/bin"
  ln -s ok_master "${TEST_TEMP_DIR}/bin/-oProxyCommand=touch pwned"
  cd "$TEST_TEMP_DIR" || return 1
  run env OKNAV_TARGET_DIR="${TEST_TEMP_DIR}/bin" ./oknav list -R
  # The name must reach ssh only after --, which ends ssh's options; without
  # it, the real ssh runs the ProxyCommand locally
  assert_mock_called SSH_CALL ' -- -oProxyCommand=touch pwned hostname'
}

@test "a sequential run stopped by SIGTERM exits 143, not 0" {
  setup_oknav_env ok0
  # timeout stand-in that is busy for 2 s and then succeeds
  cat > "${MOCK_BIN}/timeout" <<'EOF'
#!/bin/bash
sleep 2
exit 0
EOF
  chmod +x "${MOCK_BIN}/timeout"
  cd "$TEST_TEMP_DIR" || return 1
  ./oknav uptime > /dev/null 2>&1 &
  local -i pid=$! rc=0
  sleep 0.5
  kill -TERM "$pid"
  wait "$pid" || rc=$?
  ((rc == 143))
}

@test "a per-server timeout message goes to stderr, not stdout" {
  setup_oknav_env ok0
  create_mock_launcher ok0
  create_mock_timeout 124
  cd "$TEST_TEMP_DIR" || return 1
  run bash -c './oknav uptime 2>/dev/null'
  assert_output_not_contains "Execution timeout"
  run bash -c './oknav uptime 2>&1 >/dev/null'
  assert_output_contains "Execution timeout"
}

@test "a parallel per-server timeout message goes to stderr, not stdout" {
  setup_oknav_env ok0
  create_mock_launcher ok0
  create_mock_timeout 124
  cd "$TEST_TEMP_DIR" || return 1
  run bash -c './oknav -p uptime 2>/dev/null'
  assert_output_not_contains "Execution timeout"
  run bash -c './oknav -p uptime 2>&1 >/dev/null'
  assert_output_contains "Execution timeout"
}

@test "parallel mode keeps each server's stdout on stdout and stderr on stderr" {
  setup_oknav_env ok0 ok1
  local -- name
  for name in ok0 ok1; do
    printf '#!/bin/bash\necho OUT-%s\n>&2 echo ERR-%s\n' "$name" "$name" > "${MOCK_BIN}/${name}"
    chmod +x -- "${MOCK_BIN}/${name}"
  done
  cd "$TEST_TEMP_DIR" || return 1
  run bash -c './oknav -p uptime 2>/dev/null'
  ((status == 0))
  assert_output_contains "OUT-ok0"
  assert_output_not_contains "ERR-ok"
  run bash -c './oknav -p uptime 2>&1 >/dev/null'
  assert_output_contains "ERR-ok1"
  assert_output_not_contains "OUT-ok"
  # Together, each server's errors stay inside its own block, in server order
  run ./oknav -p uptime
  [[ $output == *"+++ok0:"*"OUT-ok0"*"ERR-ok0"*"+++ok1:"*"OUT-ok1"*"ERR-ok1"* ]]
}

@test "a failing server command still leaves a parallel run exiting 0" {
  setup_oknav_env ok0 ok1
  create_mock_launcher ok0 ok1
  create_mock_timeout 1
  cd "$TEST_TEMP_DIR" || return 1
  run ./oknav -p uptime
  ((status == 0))
}

@test "a parallel server job that cannot run makes oknav exit 1" {
  setup_oknav_env ok0 ok1
  create_mock_launcher ok0 ok1
  # mktemp stand-in: hand back a run dir where ok1's output file is a directory,
  # so ok1's background job fails to open it
  cat > "${MOCK_BIN}/mktemp" <<EOF
#!/bin/bash
for a in "\$@"; do
  if [[ \$a == -d ]]; then
    mkdir -p "${TEST_TEMP_DIR}/run/ok1"
    echo "${TEST_TEMP_DIR}/run"
    exit 0
  fi
done
exec /usr/bin/mktemp "\$@"
EOF
  chmod +x "${MOCK_BIN}/mktemp"
  cd "$TEST_TEMP_DIR" || return 1
  run ./oknav -p uptime
  ((status == 1))
  assert_output_contains "+++ok0:"
  assert_output_contains "1 server job"
}

#fin
