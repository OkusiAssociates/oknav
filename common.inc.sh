#!/usr/bin/env bash
#shellcheck disable=SC2015  # BCS idiom: cond && action ||: (the ||: keeps errexit quiet)
#shellcheck disable=SC2034  # VERSION, TEMP_DIR and the colours are read by the scripts that source this file
# ==============================================================================
# OKnav System - Common Include File
# ==============================================================================
# Shared configuration and utility functions for oknav and ok_master.
# Must be sourced (not executed): source common.inc.sh
#
# Provides (readonly, not exported):
#   VERSION              - OKnav version string
#   TEMP_DIR             - Temp directory (XDG_RUNTIME_DIR preferred, /tmp fallback)
#
# Exports (mutable, integer):
#   VERBOSE              - Verbose output flag (default: 1)
#   DEBUG                - Debug mode flag (default: 0)
#
# Globals read (the caller's to set):
#   HOSTNAME             - This machine's name, compared with (local-only:HOST).
#                          Bash sets it at startup; oknav and ok_master capture
#                          it with hostname(1) before resolving aliases.
#
# Arrays (populated by load_hosts_conf):
#   ALIAS_TO_FQDN        - Associative: alias → FQDN
#   ALIAS_OPTIONS        - Associative: alias → options string
#   ALIAS_LIST           - Indexed: ordered list of all aliases
#   FQDN_PRIMARY_ALIAS   - Associative: FQDN → primary (first) alias
#
# Functions:
#   vecho(), info(), warn(), success(), error() - Output messages
#   debug()              - Output if DEBUG=1
#   die()                - Print error and exit
#   remblanks()          - Strip comments and blank lines
#   valid_alias()        - Check an alias is a bare file name
#   find_hosts_conf()    - Locate hosts.conf file
#   load_hosts_conf()    - Parse hosts.conf into arrays (returns 1 on failure)
#   resolve_alias()      - Resolve alias to FQDN (checks constraints)
#   is_excluded()        - Check for (exclude) option
#   is_oknav()           - Check for (oknav) option (primary alias only)
#   get_local_only_host() - Extract hostname from (local-only:HOST)
#
# Requires: the caller sets strict mode (set -euo pipefail; shopt -s
# inherit_errexit) and SCRIPT_NAME before sourcing. Sourcing defines and
# declares only: it changes no shell option and runs no external command.
# ==============================================================================

# Library guard: must be sourced, not executed
[[ ${BASH_SOURCE[0]} != "$0" ]] || {
  >&2 echo "$(basename -- "$0"): must be sourced, not executed"
  exit 1
}

# Idempotency guard: allow re-sourcing without readonly re-declare errors
[[ -z ${_OKNAV_COMMON_LOADED:-} ]] || return 0
readonly _OKNAV_COMMON_LOADED=1

# Global configuration
### VERSION managed by version
declare -r VERSION=2.3.17
###

# Set up runtime directory for temporary files
# Use XDG_RUNTIME_DIR only when it is set: the login session that set it keeps
# it alive. Do not guess /run/user/UID when it is unset (sudo, cron): that
# directory belongs to some other session, and systemd removes it when that
# session ends, taking our temp files with it. Fall back to /tmp.
declare -r RUNTIME_DIR=${XDG_RUNTIME_DIR:-}
if [[ -n $RUNTIME_DIR && -d $RUNTIME_DIR && -w $RUNTIME_DIR ]]; then
  declare -r TEMP_DIR=$RUNTIME_DIR
else
  declare -r TEMP_DIR=/tmp
fi

# ------------------------------------------------------------------------------
# Output Control
# ------------------------------------------------------------------------------
# Define Messaging Flags (VERBOSE, DEBUG, as/if required)
declare -ix VERBOSE=1 DEBUG=0

# Define Messaging Colors (RED GREEN YELLOW etc, as/if required)
if [[ -t 1 && -t 2 ]]; then
  declare -r RED=$'\033[0;31m' GREEN=$'\033[0;32m' YELLOW=$'\033[0;33m' CYAN=$'\033[0;36m' BOLD=$'\033[1m' NC=$'\033[0m'
else
  declare -r RED='' GREEN='' YELLOW='' CYAN='' BOLD='' NC=''
fi

# ------------------------------------------------------------------------------
# Messaging Functions
# Output gating: vecho/info/success require VERBOSE=1; warn/error always output;
#   debug requires DEBUG=1 (independent of VERBOSE).
# Streams: every message goes to stderr, so $(cmd) never captures one.
# Prefixes: ◉ info, ▲ warn, ✓ success, ✗ error, 'DEBUG:' for debug.
# ------------------------------------------------------------------------------
# _msg() interpolates $SCRIPT_NAME and $1 into the printf format string
# intentionally: $1 is always a hardcoded color+icon prefix from one of the
# wrappers below (no %), and $SCRIPT_NAME comes from ${0##*/}. The
# interpolation lets printf reuse the format across "${@:2}" so multiple
# messages share one call. Do not "fix" by moving them to %s args — that
# breaks the per-arg loop.
_msg() { >&2 printf "$SCRIPT_NAME: $1 %s\n" "${@:2}"; }
error()   { _msg "$RED✗$NC" "$@"; }
# die() - Print error and exit
# Args: exit_code [message...]
die()     { (($# < 2)) || error "${@:2}"; exit "${1:-1}"; }
# Optional:
warn()    { _msg "$YELLOW▲$NC" "$@"; }
vecho()   { ((VERBOSE)) || return 0; _msg '' "$@"; }
info()    { ((VERBOSE)) || return 0; _msg "$CYAN◉$NC" "$@"; }
success() { ((VERBOSE)) || return 0; _msg "$GREEN✓$NC" "$@"; }
debug()   { ((DEBUG)) || return 0; _msg "${RED}DEBUG:$NC" "$@"; }


# ------------------------------------------------------------------------------
# noarg() - Validate that an option has a following argument
# Args: "$@" (original positional args from option-parsing loop)
# Returns 22 (message printed) if no argument follows the current option; a
#   library function returns rather than exits, and under the callers' set -e
#   the bare call below still ends the script with 22
# Usage: -x|--exclude) noarg "$@"; shift; VAR=$1 ;;
# ------------------------------------------------------------------------------
noarg() { (($# > 1)) || { error "Option ${1@Q} requires an argument"; return 22; }; }


# ------------------------------------------------------------------------------
# remblanks() - Filter out comments and blank lines
# Args: [string...] or stdin
# ------------------------------------------------------------------------------
remblanks() {
  if (($#)); then
    echo "$*" | grep -v '^[[:blank:]]*#\|^[[:blank:]]*$'
  else
    grep -v '^[[:blank:]]*#\|^[[:blank:]]*$'
  fi
}

# ==============================================================================
# hosts.conf Parsing
# ==============================================================================
# Format: FQDN  alias [alias2...] [(options)]
#
# Options (comma-separated):
#   (oknav)              Include in cluster operations (primary alias only)
#   (exclude)            Exclude from cluster (with oknav)
#   (local-only:HOST)    Only accessible from specified host
#
# Example:
#   server0.example.com  ok0 server0   (oknav)
#   devbox.local         okdev         (oknav,local-only:workstation)
#   backup.local         bak           (oknav,exclude)
#   adhoc.example.com    adhoc         # Direct access only, not in cluster
# ==============================================================================

declare -gA ALIAS_TO_FQDN=()      # alias → FQDN
declare -gA ALIAS_OPTIONS=()      # alias → options string
declare -ga ALIAS_LIST=()         # Ordered list of all aliases
declare -gA FQDN_PRIMARY_ALIAS=() # FQDN → primary (first) alias

# ------------------------------------------------------------------------------
# valid_alias() - Is this a usable launcher name?
# Args: name
# Returns: 0 for a bare file name (letters, digits, . _ -, not starting with
#   . or -), 1 otherwise. An alias becomes a /usr/local/bin symlink and a sudo
#   command, so a slash, '..' or a leading dash must never get through.
# ------------------------------------------------------------------------------
valid_alias() { [[ ${1:-} =~ ^[A-Za-z0-9_][A-Za-z0-9._-]*$ ]]; }

# ------------------------------------------------------------------------------
# find_hosts_conf() - Locate hosts.conf
# Search order: $OKNAV_HOSTS_CONF → $OKNAV_CONF_DIR (default /etc/oknav)
#   → $SCRIPT_DIR
# Returns: 0 found (path on stdout), 1 not found
# ------------------------------------------------------------------------------
find_hosts_conf() {
  # Environment override (for testing)
  if [[ -n ${OKNAV_HOSTS_CONF:-} && -f $OKNAV_HOSTS_CONF ]]; then
    echo "$OKNAV_HOSTS_CONF"
    return 0
  fi
  local -- config
  for config in "${OKNAV_CONF_DIR:-/etc/oknav}/hosts.conf" \
    "${SCRIPT_DIR:-$(dirname -- "$0")}/hosts.conf"; do
    [[ -f $config ]] && { echo "$config"; return 0; } ||:
  done
  return 1
}

# ------------------------------------------------------------------------------
# load_hosts_conf() - Parse hosts.conf into global arrays
# Args: [path] (default: auto-detect)
# Populates: ALIAS_TO_FQDN, ALIAS_OPTIONS, ALIAS_LIST, FQDN_PRIMARY_ALIAS
# Returns: 0 loaded; 1 (message printed) when hosts.conf is missing or
#   unreadable, or holds no valid entry. The caller decides whether to exit.
# Callers run it as `load_hosts_conf || die 1`, which suspends errexit inside
# it, so each step that can fail checks for itself.
# ------------------------------------------------------------------------------
load_hosts_conf() {
  local -- hosts_file=${1:-}
  local -- line fqdn options alias first_alias
  local -a fields=()
  local -- options_re='[(]([^)]*)[)][[:space:]]*$'  # empty () = no options

  # Auto-detect hosts.conf if not provided
  if [[ -z $hosts_file ]]; then
    hosts_file=$(find_hosts_conf) || {
      error "hosts.conf not found in ${OKNAV_CONF_DIR:-/etc/oknav}/ or script directory"
      return 1
    }
  fi

  # Clear previous data
  ALIAS_TO_FQDN=()
  ALIAS_OPTIONS=()
  ALIAS_LIST=()
  FQDN_PRIMARY_ALIAS=()

  [[ -f $hosts_file ]] || { error "hosts.conf not found ${hosts_file@Q}"; return 1; }
  [[ -r $hosts_file ]] || { error "Cannot read ${hosts_file@Q}"; return 1; }

  while IFS= read -r line || [[ -n "$line" ]]; do
    # Skip empty lines and comments
    [[ -z $line || "$line" =~ ^[[:space:]]*# ]] && continue ||:

    # Extract options if present: (option1,option2)
    options=''
    if [[ $line =~ $options_re ]]; then
      options="${BASH_REMATCH[1]}"
      line=${line%\(*}  # Remove options from line
    fi

    # Split into words without glob expansion: the FQDN, then its aliases
    read -ra fields <<< "$line"
    ((${#fields[@]})) || continue
    fqdn=${fields[0]}

    # Register each alias (first alias becomes primary)
    first_alias=''
    for alias in "${fields[@]:1}"; do
      if ! valid_alias "$alias"; then
        warn "Invalid alias ${alias@Q} for ${fqdn@Q}: not a bare file name, ignored"
        continue
      fi
      # First-wins on duplicate alias: warn and skip to avoid double execution
      if [[ -n ${ALIAS_TO_FQDN[$alias]:-} ]]; then
        warn "duplicate alias ${alias@Q}: keeping ${ALIAS_TO_FQDN[$alias]@Q}, ignoring ${fqdn@Q}"
        continue
      fi
      ALIAS_TO_FQDN["$alias"]=$fqdn
      ALIAS_OPTIONS["$alias"]=$options
      ALIAS_LIST+=("$alias")
      [[ -n $first_alias ]] || first_alias=$alias
    done
    # Store primary (first) alias for this FQDN
    [[ -z $first_alias ]] || FQDN_PRIMARY_ALIAS["$fqdn"]=$first_alias
  done < "$hosts_file"

  ((${#ALIAS_TO_FQDN[@]})) || { error 'No valid entries in hosts.conf'; return 1; }
  debug "Loaded ${#ALIAS_TO_FQDN[@]} aliases from ${hosts_file@Q}"
}

# ------------------------------------------------------------------------------
# resolve_alias() - Resolve alias to FQDN with constraint checking
# Args: alias
# Stdout: FQDN
# Returns: 0 success, 1 not found, 2 local-only constraint violated
# ------------------------------------------------------------------------------
resolve_alias() {
  local -- alias=$1
  local -- fqdn options required_host
  local -- local_only_re='local-only:([^,)]+)'

  fqdn=${ALIAS_TO_FQDN[$alias]:-}
  [[ -n $fqdn ]] || return 1

  options=${ALIAS_OPTIONS[$alias]:-}

  # Check local-only constraint
  if [[ $options =~ $local_only_re ]]; then
    required_host=${BASH_REMATCH[1]}
    if [[ $HOSTNAME != "$required_host" ]]; then
      error "$alias: restricted to host ${required_host@Q} (current: ${HOSTNAME@Q})"
      return 2
    fi
  fi

  echo "$fqdn"
}

# ------------------------------------------------------------------------------
# is_excluded() - Check for (exclude) option
# Args: alias
# Returns: 0 if excluded, 1 if not
# ------------------------------------------------------------------------------
is_excluded() {
  local -- alias=$1
  [[ ${ALIAS_OPTIONS[$alias]:-} == *exclude* ]]
}

# ------------------------------------------------------------------------------
# is_oknav() - Check for (oknav) option on primary alias
# Args: alias
# Returns: 0 if oknav-enabled AND primary alias, 1 otherwise
# Note: Secondary aliases for same FQDN return 1 even with (oknav)
# ------------------------------------------------------------------------------
is_oknav() {
  local -- alias=$1
  local -- options=${ALIAS_OPTIONS[$alias]:-}
  local -- fqdn=${ALIAS_TO_FQDN[$alias]:-}
  [[ $options == *oknav* ]] || return 1
  [[ ${FQDN_PRIMARY_ALIAS[$fqdn]:-} == "$alias" ]]
}

# ------------------------------------------------------------------------------
# get_local_only_host() - Extract hostname from (local-only:HOST)
# Args: alias
# Stdout: hostname or empty
# Returns: 0 always
# ------------------------------------------------------------------------------
get_local_only_host() {
  local -- alias=$1
  local -- options=${ALIAS_OPTIONS[$alias]:-}
  local -- local_only_re='local-only:([^,)]+)'
  if [[ $options =~ $local_only_re ]]; then
    echo "${BASH_REMATCH[1]}"
  fi
}

#fin
