#!/bin/bash
# ==============================================================================
# OKnav Test Suite - Test Helper
# ==============================================================================
# Shared setup, teardown, mocks, and utilities for bats tests.
# Sourced by all .bats files via: load test_helper
#
# Provides:
#   - TEST_DIR, FIXTURES_DIR, PROJECT_DIR paths
#   - MOCK_BIN directory for mock executables
#   - setup/teardown functions for test isolation
#   - Mock creation utilities
#   - Custom assertions (failure messages go to stderr; bats shows both
#     streams for a failing test)
#
# Every helper that creates files returns 1 with a message on stderr if a
# step fails, instead of leaving the test to run against a half-built setup.
# ==============================================================================

[[ ${BASH_SOURCE[0]} != "$0" ]] \
  || { >&2 echo 'test_helper.bash: load it from a bats test, do not run it'; exit 1; }

# Paths
export TEST_DIR="${BATS_TEST_DIRNAME}"
export FIXTURES_DIR="${TEST_DIR}/fixtures"
export PROJECT_DIR="${TEST_DIR}/.."

# Temporary directories (created per-test)
export TEST_TEMP_DIR=""
export MOCK_BIN=""
export MOCK_LOG=""

# Store original values for restoration
export ORIG_PATH="${PATH}"
export ORIG_HOSTNAME="${HOSTNAME:-}"

# ==============================================================================
# Setup and Teardown
# ==============================================================================

# setup() - Called before each test
# Creates isolated temp directory and mock bin directory
setup() {
  # Create unique temp directory for this test
  TEST_TEMP_DIR=$(mktemp -d -- "${BATS_TMPDIR}/oknav-test-XXXXXX") \
    || { >&2 echo 'setup: cannot create the test directory'; return 1; }
  MOCK_BIN="${TEST_TEMP_DIR}/mock-bin"
  MOCK_LOG="${TEST_TEMP_DIR}/mock.log"

  mkdir -p -- "$MOCK_BIN" || { >&2 echo "setup: cannot create ${MOCK_BIN}"; return 1; }

  # Prepend mock bin to PATH
  #bcscheck disable=BCS1002  # the mocks in MOCK_BIN must shadow the real commands
  export PATH="${MOCK_BIN}:${ORIG_PATH}"

  # Set SCRIPT_NAME for common.inc.sh (required before sourcing)
  export SCRIPT_NAME="test"

  # Point the system config directory (hosts.conf, relay.conf) at a per-test
  # directory, empty unless a test writes there, so the test machine's own
  # /etc/oknav never takes part
  export OKNAV_CONF_DIR="${TEST_TEMP_DIR}/etc-oknav"

  create_guard_mocks || return 1
}

# teardown() - Called after each test
# Fails the test if it reached an unmocked sudo or ssh, or an installed
# launcher (see create_guard_mocks), then cleans up and restores environment
teardown() {
  local -- leaks=''
  [[ ! -f ${MOCK_LOG:-} ]] \
    || leaks=$(grep -E -- '^(UNMOCKED_CALL|INSTALLED_LAUNCHER):' "$MOCK_LOG") ||:

  # Restore original PATH
  #bcscheck disable=BCS1002  # puts back the PATH that setup() saved
  export PATH="${ORIG_PATH}"

  # Restore hostname
  export HOSTNAME="${ORIG_HOSTNAME}"

  # Clear the config overrides
  unset OKNAV_HOSTS_CONF OKNAV_CONF_DIR

  # Clean up temp directory
  if [[ -n "$TEST_TEMP_DIR" && -d "$TEST_TEMP_DIR" ]]; then
    # Warn and go on: the leak report below must still run
    rm -rf -- "$TEST_TEMP_DIR" || >&2 echo "teardown: cannot remove ${TEST_TEMP_DIR@Q}"
  fi

  if [[ -n $leaks ]]; then
    >&2 echo 'Test isolation: this test reached a real command; mock it:'
    >&2 echo "$leaks"
    return 1
  fi
}

# ==============================================================================
# Mock Creation Utilities
# ==============================================================================

# create_guard_mocks() - Default sudo and ssh that refuse to run (setup calls it)
# The scripts under test put MOCK_BIN first in their pinned PATH, so without
# these a test that forgets a mock would run the real sudo (as root) or ssh
# and reach the network. Each logs UNMOCKED_CALL, which fails the test in
# teardown. create_mock_sudo and create_mock_ssh replace them.
create_guard_mocks() {
  local -- name
  for name in sudo ssh; do
    cat > "${MOCK_BIN}/${name}" <<EOF || { >&2 echo "create_guard_mocks: cannot write ${name}"; return 1; }
#!/bin/bash
echo "UNMOCKED_CALL: ${name} \$*" >> "$MOCK_LOG"
>&2 echo "test guard: ${name} is not mocked in this test; the real one was not run"
exit 97
EOF
    chmod +x -- "${MOCK_BIN}/${name}" || { >&2 echo "create_guard_mocks: cannot chmod ${name}"; return 1; }
  done
}

# create_mock_ssh() - Create mock SSH that logs calls
# Usage: create_mock_ssh [exit_code] [output]
create_mock_ssh() {
  local exit_code="${1:-0}"
  local output="${2:-}"

  # Export MOCK_LOG so subprocesses can use it
  export MOCK_LOG

  cat > "${MOCK_BIN}/ssh" <<EOF || { >&2 echo 'create_mock_ssh: cannot write the mock'; return 1; }
#!/bin/bash
echo "SSH_CALL: \$*" >> "$MOCK_LOG"
${output:+echo "$output"}
exit $exit_code
EOF
  chmod +x -- "${MOCK_BIN}/ssh" || { >&2 echo 'create_mock_ssh: cannot chmod the mock'; return 1; }
}

# create_mock_sudo() - Create mock sudo that executes command without privilege
# Usage: create_mock_sudo
create_mock_sudo() {
  # Export MOCK_LOG so subprocesses can use it
  export MOCK_LOG

  cat > "${MOCK_BIN}/sudo" <<EOF || { >&2 echo 'create_mock_sudo: cannot write the mock'; return 1; }
#!/bin/bash
# Mock sudo: log and execute without actual privilege escalation
echo "SUDO_CALL: \$*" >> "$MOCK_LOG"
# Execute the command (first arg after sudo, after the -- that ends sudo's options)
[[ \${1:-} == -- ]] && shift
# ...unless it is an installed launcher (a link to ok_master outside this
# test's directory): that would connect for real. create_mock_launcher stubs
# the launchers a test needs.
cmd=\$(type -P -- "\${1:-}") || cmd=''
if [[ -n \$cmd && \$cmd != "$TEST_TEMP_DIR"/* && \$(readlink -f -- "\$cmd") == */ok_master ]]; then
  echo "INSTALLED_LAUNCHER: \$cmd \$*" >> "$MOCK_LOG"
  >&2 echo "test guard: refusing to run the installed launcher \$cmd"
  exit 97
fi
"\$@"
EOF
  chmod +x -- "${MOCK_BIN}/sudo" || { >&2 echo 'create_mock_sudo: cannot chmod the mock'; return 1; }
}

# create_mock_timeout() - Create mock timeout command
# Usage: create_mock_timeout [exit_code]
create_mock_timeout() {
  local exit_code="${1:-0}"

  # Export MOCK_LOG so subprocesses can use it
  export MOCK_LOG

  cat > "${MOCK_BIN}/timeout" <<EOF || { >&2 echo 'create_mock_timeout: cannot write the mock'; return 1; }
#!/bin/bash
echo "TIMEOUT_CALL: \$*" >> "$MOCK_LOG"
shift  # Remove timeout duration
"\$@"  # Execute remaining command
exit $exit_code
EOF
  chmod +x -- "${MOCK_BIN}/timeout" || { >&2 echo 'create_mock_timeout: cannot chmod the mock'; return 1; }
}

# create_mock_hostname() - Create mock hostname command
# Usage: create_mock_hostname <hostname>
create_mock_hostname() {
  local hostname="$1"

  cat > "${MOCK_BIN}/hostname" <<EOF || { >&2 echo 'create_mock_hostname: cannot write the mock'; return 1; }
#!/bin/bash
echo "$hostname"
EOF
  chmod +x -- "${MOCK_BIN}/hostname" || { >&2 echo 'create_mock_hostname: cannot chmod the mock'; return 1; }
}

# create_mock_launcher() - Stub server launchers (ok0, ok1 ...) in MOCK_BIN
# Usage: create_mock_launcher <name>...
# The mock sudo runs its arguments, so without a stub `sudo ok0` would reach
# the launcher installed in /usr/local/bin and go out to the network.
create_mock_launcher() {
  local name
  export MOCK_LOG
  for name in "$@"; do
    cat > "${MOCK_BIN}/${name}" <<EOF || { >&2 echo "create_mock_launcher: cannot write ${name}"; return 1; }
#!/bin/bash
echo "LAUNCHER_CALL: ${name} \$*" >> "$MOCK_LOG"
EOF
    chmod +x -- "${MOCK_BIN}/${name}" || { >&2 echo "create_mock_launcher: cannot chmod ${name}"; return 1; }
  done
}

# copy_script() - Copy a project script into a test directory, mocks visible
# Usage: copy_script <name> <dest_dir>
# oknav and ok_master pin PATH (declare -rx PATH=...) so an inherited PATH
# cannot substitute a command. The copy gets MOCK_BIN put in front of that
# line, so the test's mocks still win; the scripts in the repo are untouched.
# ok_master also calls /usr/bin/ssh by absolute path (a launcher may be named
# ssh, and the launcher directory leads PATH); the copy calls plain ssh, so
# the mock ssh, or the guard, is what runs.
copy_script() {
  local name="$1" dest_dir="$2"
  cp -- "${PROJECT_DIR}/${name}" "${dest_dir}/" || { >&2 echo "copy_script: cannot copy ${name}"; return 1; }
  sed -i -e "s|^declare -rx PATH=|declare -rx PATH=${MOCK_BIN}:|" -e 's|/usr/bin/ssh |ssh |g' \
    -- "${dest_dir}/${name}" \
    || { >&2 echo "copy_script: cannot point ${dest_dir}/${name} at MOCK_BIN"; return 1; }
}

# create_server_symlinks() - Create ok* symlinks for testing
# Usage: create_server_symlinks <target_dir> [servers...]
# Example: create_server_symlinks "$TEST_TEMP_DIR" ok0 ok1 ok2
create_server_symlinks() {
  local target_dir="$1"
  shift
  local servers=("$@")
  local -- server

  # Default to ok0, ok1, ok2 if no servers specified
  if ((${#servers[@]} == 0)); then
    servers=(ok0 ok1 ok2)
  fi

  # Copy ok_master to target dir
  copy_script ok_master "$target_dir" || return 1  # copy_script has said why
  cp -- "${PROJECT_DIR}/common.inc.sh" "${target_dir}/" \
    || { >&2 echo 'create_server_symlinks: cannot copy common.inc.sh'; return 1; }

  # Create symlinks
  for server in "${servers[@]}"; do
    ln -sf -- ok_master "${target_dir}/${server}" \
      || { >&2 echo "create_server_symlinks: cannot create ${server}"; return 1; }
  done
}

# create_hosts_conf() - Create a hosts.conf file for testing
# Usage: create_hosts_conf <target_dir> [entry...]
# Each entry is a full line: "fqdn alias1 [alias2...] [(options)]"
# Example: create_hosts_conf "$TEST_TEMP_DIR" "server0.test.local ok0" "devbox.local okdev (local-only:testhost)"
# NOTE: Also exports OKNAV_HOSTS_CONF to override system config lookup
create_hosts_conf() {
  local target_dir="$1"
  shift
  local entries=("$@")

  # Default entries if none provided (with oknav for cluster tests)
  if ((${#entries[@]} == 0)); then
    entries=(
      "server0.test.local  ok0  (oknav)"
      "server1.test.local  ok1  (oknav)"
      "server2.test.local  ok2  (oknav)"
    )
  fi

  # Write entries to hosts.conf
  {
    echo "# Test hosts.conf"
    printf '%s\n' "${entries[@]}"
  } > "${target_dir}/hosts.conf" \
    || { >&2 echo "create_hosts_conf: cannot write ${target_dir}/hosts.conf"; return 1; }

  # Export override so tests use this hosts.conf, whatever OKNAV_CONF_DIR holds
  export OKNAV_HOSTS_CONF="${target_dir}/hosts.conf"
}

# ==============================================================================
# Assertion Helpers
# ==============================================================================

# assert_output_contains() - Check if output contains substring
# Usage: assert_output_contains "expected string"
assert_output_contains() {
  local expected="$1"
  if [[ "$output" != *"$expected"* ]]; then
    >&2 echo "Expected output to contain: $expected"
    >&2 echo "Actual output: $output"
    return 1
  fi
}

# assert_output_not_contains() - Check if output does NOT contain substring
# Usage: assert_output_not_contains "unexpected string"
assert_output_not_contains() {
  local unexpected="$1"
  if [[ "$output" == *"$unexpected"* ]]; then
    >&2 echo "Expected output NOT to contain: $unexpected"
    >&2 echo "Actual output: $output"
    return 1
  fi
}

# assert_line_contains() - Check if specific line contains substring
# Usage: assert_line_contains <line_number> "expected string"
assert_line_contains() {
  local line_num="$1"
  local expected="$2"
  # shellcheck disable=SC2154  # lines is set by bats' run
  if [[ "${lines[$line_num]}" != *"$expected"* ]]; then
    >&2 echo "Expected line $line_num to contain: $expected"
    >&2 echo "Actual line: ${lines[$line_num]}"
    return 1
  fi
}

# assert_mock_called() - Check if mock was called with specific args
# Usage: assert_mock_called "SSH_CALL" "expected args"
assert_mock_called() {
  local call_type="$1"
  local expected_args="$2"

  if [[ ! -f "$MOCK_LOG" ]]; then
    >&2 echo "Mock log not found: $MOCK_LOG"
    return 1
  fi

  if ! grep -q -- "${call_type}:.*${expected_args}" "$MOCK_LOG"; then
    >&2 echo "Expected mock call: ${call_type}: ... ${expected_args}"
    >&2 echo "Actual calls:"
    >&2 cat -- "$MOCK_LOG"
    return 1
  fi
}

# assert_mock_not_called() - Check that mock was NOT called
# Usage: assert_mock_not_called "SSH_CALL"
assert_mock_not_called() {
  local call_type="$1"

  if [[ -f "$MOCK_LOG" ]] && grep -q -- "${call_type}:" "$MOCK_LOG"; then
    >&2 echo "Expected no mock calls of type: ${call_type}"
    >&2 echo "But found:"
    >&2 grep -- "${call_type}:" "$MOCK_LOG"
    return 1
  fi
}

# assert_file_exists() - Check if file exists
# Usage: assert_file_exists "/path/to/file"
assert_file_exists() {
  local file="$1"
  if [[ ! -f "$file" ]]; then
    >&2 echo "Expected file to exist: $file"
    return 1
  fi
}

# assert_file_not_exists() - Check that file does NOT exist
# Usage: assert_file_not_exists "/path/to/file"
assert_file_not_exists() {
  local file="$1"
  if [[ -f "$file" ]]; then
    >&2 echo "Expected file NOT to exist: $file"
    return 1
  fi
}

# ==============================================================================
# Utility Functions
# ==============================================================================

# source_common() - Source common.inc.sh in test context
# Sets required SCRIPT_NAME before sourcing
source_common() {
  local -- lib="${PROJECT_DIR}/common.inc.sh"
  export SCRIPT_NAME="${1:-test}"
  [[ -f $lib ]] || { >&2 echo "source_common: missing ${lib@Q}"; return 1; }
  # shellcheck source=../common.inc.sh
  source -- "$lib" || { >&2 echo "source_common: cannot source ${lib@Q}"; return 1; }
}

# run_ok_master() - Run ok_master via symlink with mocked SSH
# Usage: run_ok_master <symlink_name> [args...]
# Example: run_ok_master ok0 -D uptime
run_ok_master() {
  local symlink_name="$1"
  shift

  create_server_symlinks "$TEST_TEMP_DIR" || return 1
  create_mock_ssh 0 || return 1

  # Export environment for subprocess
  export PATH MOCK_LOG

  # Run via symlink (cd required for script to find common.inc.sh)
  cd -- "$TEST_TEMP_DIR" || return 1
  run "./${symlink_name}" "$@"
}

# run_oknav() - Run oknav orchestrator with mocked commands
# Usage: run_oknav [args...]
run_oknav() {
  create_server_symlinks "$TEST_TEMP_DIR" || return 1
  create_mock_launcher ok0 ok1 ok2 || return 1
  create_mock_sudo || return 1
  create_mock_timeout 0 || return 1

  # Copy oknav script
  copy_script oknav "$TEST_TEMP_DIR" || return 1

  # Export environment for subprocess
  export PATH MOCK_LOG

  cd -- "$TEST_TEMP_DIR" || return 1
  run "./oknav" "$@"
}

#fin
