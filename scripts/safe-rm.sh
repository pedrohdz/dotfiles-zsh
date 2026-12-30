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
#                `.` or `..` component, contains `..` anywhere, or goes
#                through a symlink: every component but the last must be a
#                real directory.  The last one may be a symlink, and then
#                the link is removed, not what it points to.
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
# SAFE_RM_DIR without empty components, such as the one a trailing / leaves.
REMOVE_PATH=''


#------------------------------------------------------------------------------
# Functions
#------------------------------------------------------------------------------
# refuse <reason>: say why the name is not removed, and stop.
refuse() {
  fatal "Refusing to remove '$SAFE_RM_DIR': $1"
}

# check_name: stop unless SAFE_RM_DIR is one relative path with no . or ..
# in it and no symlink above its last component.  Sets REMOVE_PATH.
check_name() {
  local _part _walk=''
  local -i _i
  local -a _parts _names=()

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
    [[ -z "$_part" ]] || _names+=("$_part")
  done

  # rm follows a symlink in the middle of a path, out of the checkout.
  for (( _i = 0; _i < ${#_names[@]}; _i++ )); do
    _walk+="${_names[_i]}"
    if (( _i < ${#_names[@]} - 1 )) && [[ -L "$_walk" ]]; then
      refuse "'$_walk' is a symlink"
    fi
    _walk+='/'
  done
  REMOVE_PATH=${_walk%/}
}


#------------------------------------------------------------------------------
# Main
#------------------------------------------------------------------------------
check_name

log "removing '$REMOVE_PATH'"
exec rm -rf -- "$REMOVE_PATH"
