#! /usr/bin/env bash
set -o errexit
set -o pipefail
set -o nounset


# Removes one named directory (or file) under the current directory, after
# refusing names that could reach anything else.  The `clean-*` targets run
# this; see docs/convention-makefile.md, Generated files and cleaning.
#
# Environment:
#   SAFE_RM_DIR  The path to remove.  Required.  It is refused when it is
#                empty or blank, has more than one word, is absolute, has a
#                `.` or `..` component, or contains `..` anywhere.
#
# The name comes in the environment, never on a command line, so a Makefile
# does not have to quote it.

SCRIPT_DIR=$(
  builtin cd -- "$(dirname -- "${BASH_SOURCE[0]}")" &> /dev/null \
    && pwd
)
# shellcheck source=scripts/lib/common.sh
source "$SCRIPT_DIR/lib/common.sh"

SAFE_RM_DIR=${SAFE_RM_DIR:-}


#------------------------------------------------------------------------------
# Functions
#------------------------------------------------------------------------------
# refuse <reason>: say why the name is not removed, and stop.
refuse() {
  fatal "Refusing to remove '$SAFE_RM_DIR': $1"
}

# check_name: stop unless SAFE_RM_DIR is one relative path with no . or ..
# in it.
check_name() {
  local _part
  local -a _parts

  [[ -n "${SAFE_RM_DIR//[[:space:]]/}" ]] \
    || refuse 'the name is empty'
  [[ "$SAFE_RM_DIR" != *[[:space:]]* ]] \
    || refuse 'the name is more than one word'
  [[ "$SAFE_RM_DIR" != /* ]] \
    || refuse 'the path is absolute'
  [[ "$SAFE_RM_DIR" != *..* ]] \
    || refuse "the path contains '..'"

  IFS=/ read -r -a _parts <<< "$SAFE_RM_DIR"
  for _part in "${_parts[@]}"; do
    [[ "$_part" != '.' ]] \
      || refuse "the path has a '.' component"
  done
}


#------------------------------------------------------------------------------
# Main
#------------------------------------------------------------------------------
check_name

log "removing '$SAFE_RM_DIR'"
exec rm -rf -- "$SAFE_RM_DIR"
