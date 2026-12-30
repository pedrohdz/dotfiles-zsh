#! /usr/bin/env bash
set -o errexit
set -o pipefail
set -o nounset


# Checks a Makefile against the rules in docs/convention-makefile.md that a
# program can check.  It reads Make's own database (`make -pq`), not the text
# of the file, except for the `## name: description` lines, which are
# comments and so are not in the database.  Run it from the directory that
# holds the Makefile; the paths in `PATH@TASK` targets are checked there.
#
# Environment:
#   MAKE      The make to run.  Default: make.
#   MAKEFILE  The Makefile to check.  Default: Makefile.

MAKE=${MAKE:-make}
MAKEFILE=${MAKEFILE:-Makefile}

# A target name: lowercase words joined by dashes.
NAME_PATTERN='[a-z0-9]+(-[a-z0-9]+)*'
# Names these repos leave undefined: `test` is the tests target, the gates
# are pre-commit-*, and `clean-all` does not include a distclean.
FORBIDDEN_NAMES=' all check distclean '

SCRIPT_DIR=$(
  builtin cd -- "$(dirname -- "${BASH_SOURCE[0]}")" &> /dev/null \
    && pwd
)
# shellcheck source=scripts/lib/common.sh
source "$SCRIPT_DIR/lib/common.sh"

_ERRORS=0
_TARGET_COUNT=0
_DB=''
# Name of each target, and 1 when it is phony.
declare -A _PHONY=()
# Prerequisites of each target, as one string.
declare -A _PREREQS=()
# Name of each `##` documented target.
declare -A _DOCS=()


#------------------------------------------------------------------------------
# Helper functions
#------------------------------------------------------------------------------
# problem <text>: report one finding and count it.
problem() {
  echo "ERROR - $MAKEFILE: $*" >&2
  _ERRORS=$((_ERRORS + 1))
}

# run_make <args>: make with none of the caller's make settings, so a
# parent's -j, -n or jobserver cannot change what the check sees, and in the
# C locale, because the database markers read below are translated otherwise.
run_make() {
  env -u MAKEFLAGS -u MFLAGS -u GNUMAKEFLAGS -u MAKELEVEL LC_ALL=C \
    "$MAKE" --file "$MAKEFILE" "$@"
}

# db_var <name>: the value of a variable in the database.
db_var() {
  awk -v name="$1" '
    $1 == name && $2 ~ /^[:+?]?=$/ {
      sub(/^[^=]*= ?/, ""); print; exit
    }' <<< "$_DB"
}

# has_word <words> <word>: true when <word> is one of the space-separated
# <words>.
has_word() {
  [[ " $1 " == *" $2 "* ]]
}

# list_targets: one line per target in the database: name, 1 or 0 for phony,
# and the prerequisites, separated by tabs.  Then one `P<TAB>pattern` line for
# each pattern rule the Makefile itself defines.
list_targets() {
  awk '
    function flush() {
      if (name != "" && !not_a_target) {
        if (section == "files") {
          printf "T\t%s\t%d\t%s\n", name, phony, prereqs
        } else if (section == "implicit" && user_rule) {
          printf "P\t%s\n", name
        }
      }
      name = ""; phony = 0; prereqs = ""; user_rule = 0; not_a_target = 0
    }
    /^# Implicit Rules/ { flush(); section = "implicit"; next }
    /^# Files/          { flush(); section = "files"; next }
    /^# Finished Make data base/ { flush(); section = ""; next }
    /^$/ { flush(); next }
    /^# Not a target:/ { not_a_target = 1; next }
    /^#  Phony target/ { phony = 1; next }
    /^#  recipe to execute \(from / { user_rule = 1; next }
    /^#/ { next }
    /^\t/ { next }
    section != "" && name == "" && /^[^ \t#][^:]*:/ {
      line = $0
      sub(/:.*/, "", line)
      rest = $0
      sub(/^[^:]*:+ */, "", rest)
      # A target-specific variable looks like `name: VAR = value`.
      if (rest ~ /^[A-Za-z_.][A-Za-z0-9_.]* *[:+?]?=/) next
      name = line; prereqs = rest
    }
    END { flush() }' <<< "$_DB"
}

# list_docs: the name of each `## name: description` line in each file the
# Makefile is made of.
list_docs() {
  local _file _line _list

  _list=$(db_var MAKEFILE_LIST)
  for _file in $_list; do
    while IFS= read -r _line || [[ -n "$_line" ]]; do
      if [[ "$_line" =~ ^##\ ([^\ :]+):\  ]]; then
        echo "${BASH_REMATCH[1]}"
      fi
    done < "$_file"
  done
}

# is_global_target <name>: true for a phony target with no / in its name.
is_global_target() {
  [[ "${_PHONY[$1]:-0}" == 1 && "$1" != */* ]]
}


#------------------------------------------------------------------------------
# Functions
#------------------------------------------------------------------------------
# read_database: fill _DB, _PHONY and _PREREQS, and report pattern rules.
read_database() {
  local _status=0 _kind _name _phony _prereqs

  _DB=$(run_make -pq) || _status=$?
  # With -q, 1 means "a target would be rebuilt", which is expected.
  if (( _status > 1 )); then
    fatal "$MAKEFILE: make could not read it (exit status $_status)"
  fi

  while IFS=$'\t' read -r _kind _name _phony _prereqs; do
    case "$_kind" in
      T)
        _PHONY[$_name]=$_phony
        _PREREQS[$_name]=$_prereqs
        ;;
      P)
        problem "pattern rule '$_name': use a static pattern rule" \
          "(targets: %@task:), so .PHONY applies (rule 12)"
        ;;
    esac
  done < <(list_targets)
}

# check_preamble: the settings in rule 2.
check_preamble() {
  local _value _first _name

  _value=$(db_var SHELL)
  [[ "$_value" == 'bash' ]] \
    || problem "SHELL is '$_value', want 'bash' (rule 2)"

  _value=$(db_var .SHELLFLAGS)
  [[ "$_value" == '-o errexit -o nounset -o pipefail -c' ]] \
    || problem ".SHELLFLAGS is '$_value', want" \
      "'-o errexit -o nounset -o pipefail -c' (rule 2)"

  _value=$(db_var .DEFAULT_GOAL)
  [[ "$_value" == 'help' ]] \
    || problem ".DEFAULT_GOAL is '$_value', want 'help' (rule 2)"

  [[ -n "${_PHONY[.DELETE_ON_ERROR]:-}" ]] \
    || problem '.DELETE_ON_ERROR is not set (rule 2)'

  if [[ -z "${_PHONY[.SUFFIXES]+set}" ]]; then
    problem '.SUFFIXES is not set (rule 2)'
  elif [[ -n "${_PREREQS[.SUFFIXES]}" ]]; then
    problem ".SUFFIXES is not empty: ${_PREREQS[.SUFFIXES]} (rule 2)"
  fi

  # MAKEFLAGS is a string of flag letters, then the long options.
  _value=$(db_var MAKEFLAGS)
  _first=${_value%% *}
  [[ "$_first" == -* ]] && _first=''
  [[ "$_first" == *r* ]] \
    || problem 'MAKEFLAGS lacks --no-builtin-rules (rule 2)'
  has_word "$_value" '--warn-undefined-variables' \
    || problem 'MAKEFLAGS lacks --warn-undefined-variables (rule 2)'
  has_word "$_value" '-Otarget' \
    || problem 'MAKEFLAGS lacks --output-sync=target (rule 2)'
  [[ "$_first" != *k* ]] \
    || problem 'MAKEFLAGS sets -k; leave it to whoever runs make (rule 2)'
  for _name in $_value; do
    [[ "$_name" != -j* ]] \
      || problem 'MAKEFLAGS sets -j; leave it to whoever runs make (rule 2)'
  done
}

# check_target <name>: the naming rules for one target.
check_target() {
  local _target=$1 _path _task

  if has_word "$FORBIDDEN_NAMES" "$_target"; then
    problem "target '$_target' is not defined in these repos (rule 9, 23)"
  fi

  if [[ "$_target" == *@* ]]; then
    _path=${_target%@*}
    _task=${_target##*@}
    [[ -e "$_path" ]] \
      || problem "target '$_target': '$_path' does not exist (rule 11)"
    is_global_target "$_task" \
      || problem "target '$_target': '$_task' is not a global target (rule 11)"
    [[ "${_PHONY[$_target]}" == 1 ]] \
      || problem "target '$_target' is not .PHONY (rule 13)"
  elif [[ "$_target" == */* ]]; then
    [[ "${_PHONY[$_target]}" == 0 ]] \
      || problem "target '$_target' has a / so it is a file; remove .PHONY" \
        "(rule 11, 13)"
  elif [[ "${_PHONY[$_target]}" == 1 ]]; then
    [[ "${_target#_}" =~ ^${NAME_PATTERN}$ ]] \
      || problem "target '$_target' is not lowercase and dash-delimited" \
        "(rule 9)"
  else
    # A real file in the current directory has an extension.
    [[ "$_target" == *.* ]] \
      || problem "target '$_target' is not .PHONY (rule 13)"
  fi
}

# check_docs <name>: whether one target is documented as rule 14 asks.
check_docs() {
  local _target=$1 _doc=$1

  # A PATH@TASK family has one `## <path>@task` line.
  if [[ "$_target" == *@* ]]; then
    _doc="<path>@${_target##*@}"
  fi

  [[ "${_PHONY[$_target]}" == 1 ]] || return 0

  if [[ "$_target" == _* ]]; then
    [[ -z "${_DOCS[$_doc]:-}" ]] \
      || problem "private target '$_target' has a ## line (rule 14)"
  else
    [[ -n "${_DOCS[$_doc]:-}" ]] \
      || problem "public target '$_target' has no '## $_doc: ...' line" \
        "(rule 14)"
  fi
}

# check_targets: every target in the database.
check_targets() {
  local _target

  # Sorted, so the findings come out in the same order every run.
  while IFS= read -r _target; do
    # Special targets such as .PHONY and .DELETE_ON_ERROR.
    [[ "$_target" != .* ]] || continue
    _TARGET_COUNT=$((_TARGET_COUNT + 1))
    check_target "$_target"
    check_docs "$_target"
  done < <(printf '%s\n' "${!_PHONY[@]}" | sort)
}

# check_doc_lines: every ## line names a target, once.
check_doc_lines() {
  local _doc _task
  declare -A _seen=()

  while IFS= read -r _doc; do
    [[ -n "$_doc" ]] || continue
    if [[ -n "${_seen[$_doc]:-}" ]]; then
      problem "'## $_doc: ...' appears more than once (rule 14)"
    fi
    _seen[$_doc]=1
    _DOCS[$_doc]=1

    if [[ "$_doc" == '<path>@'* ]]; then
      _task=${_doc#'<path>@'}
      is_global_target "$_task" \
        || problem "'## $_doc: ...': '$_task' is not a global target" \
          "(rule 11, 14)"
    else
      [[ -n "${_PHONY[$_doc]+set}" ]] \
        || problem "'## $_doc: ...' documents a target that does not exist" \
          "(rule 14)"
    fi
  done < <(list_docs)
}

# check_help: `make help` works.
check_help() {
  [[ "${_PHONY[help]:-0}" == 1 ]] \
    || { problem "no 'help' target (rule 2, 15)"; return 0; }
  run_make help > /dev/null \
    || problem "'make help' failed (rule 15)"
}


#------------------------------------------------------------------------------
# Main
#------------------------------------------------------------------------------
[[ -f "$MAKEFILE" ]] \
  || fatal "$MAKEFILE: not found (run this from the repo root)"

read_database
check_preamble
check_doc_lines
check_targets
check_help

if (( _ERRORS > 0 )); then
  fatal "$MAKEFILE: $_ERRORS problem(s) found"
fi
log "$MAKEFILE: checked $_TARGET_COUNT target(s), no problems found"
