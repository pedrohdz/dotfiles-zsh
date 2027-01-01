# wt: jump between the worktrees of a bare-layout project (@main, @feature,
# ...), keeping the directory you are in when the target has it.
#
# Needs __phdz_dirring_cd and __phdz_logf_error from 800-dirring.zsh, which
# sorts first.  Completion: site-functions/_wt.

#------------------------------------------------------------------------------
# Helpers
#------------------------------------------------------------------------------
# The paths of the checked-out worktrees, one per line (the bare repository
# itself is not listed).
function __phdz_wt_paths ()
{
  git worktree list --porcelain 2> /dev/null \
    | awk '
        /^worktree / { p = substr($0, 10) }
        /^bare$/     { p = "" }
        /^$/         { if (p != "") print p; p = "" }
        END          { if (p != "") print p }
      '
}


#------------------------------------------------------------------------------
# Public interface
#------------------------------------------------------------------------------
# wt [-r] [NAME[/SUBDIR]]
#
#   wt               @main, in the directory you are in (or its root)
#   wt NAME          the same, for the worktree NAME (the @ is optional)
#   wt -r [NAME]     the root of the worktree
#   wt .             the root of the current worktree
#   wt NAME/SUBDIR   SUBDIR of the worktree; it must exist
function wt ()
{
  local -i _root_only=0
  if [[ ${1:-} == -r ]]; then
    _root_only=1
    shift
  fi
  if (( $# > 1 )); then
    >&2 print 'Usage: wt [-r] [NAME[/SUBDIR]]'
    return 2
  fi

  local _arg=${1:-main}
  local _name=${_arg%%/*}
  local _sub=''
  [[ $_arg == */* ]] && _sub=${_arg#*/}
  _sub=${_sub%/}
  _name=${_name#@}

  # The current worktree, and where we are inside it.  Both are empty when
  # not in a worktree (the project directory, say), which is fine for a jump
  # to a root.
  local _top _rel=''
  _top=$(git rev-parse --show-toplevel 2> /dev/null)
  if [[ -n $_top && ${PWD:A} == $_top/* ]]; then
    _rel=${${PWD:A}#$_top/}
  fi

  local _target _path
  if [[ $_name == . ]]; then
    if [[ -z $_top ]]; then
      __phdz_logf_error "Not in a worktree"
      return 1
    fi
    _target=$_top
    (( _root_only = 1 ))
  else
    for _path in ${(f)"$(__phdz_wt_paths)"}; do
      if [[ ${_path:t} == "@$_name" || ${_path:t} == "$_name" ]]; then
        _target=$_path
        break
      fi
    done
    if [[ -z $_target ]]; then
      __phdz_logf_error "No worktree named: %s" "$_name"
      return 1
    fi
  fi

  if [[ -n $_sub ]]; then
    if [[ ! -d $_target/$_sub ]]; then
      __phdz_logf_error "No such directory: %s" "$_target/$_sub"
      return 1
    fi
    __phdz_dirring_cd "$_target/$_sub"
  elif (( _root_only )) || [[ -z $_rel ]]; then
    __phdz_dirring_cd "$_target"
  elif [[ -d $_target/$_rel ]]; then
    __phdz_dirring_cd "$_target/$_rel"
  else
    >&2 print "No ${_rel} in ${_target:t}; going to its root"
    __phdz_dirring_cd "$_target"
  fi
}
