# shellcheck shell=bash
# Shared helpers for scripts/*.sh. Source it; don't execute it:
#
#   # shellcheck source=scripts/lib/common.sh
#   source "$(dirname -- "${BASH_SOURCE[0]}")/lib/common.sh"

if [[ "${BASH_SOURCE[0]}" == "${0}" ]]; then
  echo "ERROR - $0: must be sourced, not executed" >&2
  exit 1
fi


#------------------------------------------------------------------------------
# Helper functions
#------------------------------------------------------------------------------
# log <text>: a progress or status message on stderr, marked with `:: `.
log() {
  echo ":: $*" >&2
}

fatal() {
  echo "FATAL - $*" >&2
  exit 1
}

warn() {
  echo "WARN - $*" >&2
}

is_macos() {
  [[ "$(uname -s)" == 'Darwin' ]]
}

# assert_set <name> <value>: fatal unless <value> is non-empty.
assert_set() {
  [[ -n "$2" ]] \
    || fatal "$1 must be set"
}

# vim: filetype=bash
