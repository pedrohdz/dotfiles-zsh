# shellcheck shell=bash
#
# Sourced from shell.nix's shellHook.  Exports DOTFILES_ZSH_SHELL, which the
# Makefile checks against .nix-shell-id, and registers the git pre-commit
# hook.  No strict mode here: it would leak into the interactive shell.

if [[ "${BASH_SOURCE[0]}" == "${0}" ]]; then
  echo "ERROR - $0: must be sourced, not executed" >&2
  exit 1
fi


#------------------------------------------------------------------------------
# Functions
#------------------------------------------------------------------------------
# _shell_env_log <level> <text>: INFO is a progress message, marked with
# `:: `; any other level is the prefix of an error or warning.
_shell_env_log() {
  if [[ "$1" == 'INFO' ]]; then
    echo ":: shell-env: $2" >&2
  else
    echo "$1 - shell-env: $2" >&2
  fi
}

# _shell_env_set_id <root>: the id is tied to the checkout path, so a
# nix-shell entered in one clone or worktree cannot drive make in another.
_shell_env_set_id() {
  export DOTFILES_ZSH_SHELL="dotfiles-zsh:$1"
  echo "$DOTFILES_ZSH_SHELL" > "$1/.nix-shell-id"
}

# _shell_env_git_at_least <major.minor>: true when git is at least that.
_shell_env_git_at_least() {
  local _have

  _have=$(git --version 2> /dev/null \
    | sed -E -n 's/^git version ([0-9]+\.[0-9]+).*/\1/p')
  [[ -n "$_have" ]] \
    && [[ "$(printf '%s\n%s\n' "$1" "$_have" | sort -V | head -n 1)" == "$1" ]]
}

# _shell_env_git_hook <root>: registers `make -j pre-commit-fast` as a
# repo-local, config-based git hook (git >= 2.54).  It coexists with any
# other hooks and does not need core.hooksPath.  A config that cannot be
# written is a warning: a read-only .git/config must not stop the shell.
_shell_env_git_hook() {
  local _name='hook.pre-commit-fast'
  local _event='pre-commit'
  local _command='make -j pre-commit-fast'

  # An older git writes the keys and never runs the hook.
  if ! _shell_env_git_at_least 2.54; then
    _shell_env_log WARN 'git is older than 2.54; pre-commit hook not installed'
    return 0
  fi

  if [[ "$(git -C "$1" config --local --get "$_name.event" 2> /dev/null)" == "$_event" ]] \
    && [[ "$(git -C "$1" config --local --get "$_name.command" 2> /dev/null)" == "$_command" ]]; then
    return 0
  fi

  if git -C "$1" config --local --replace-all "$_name.event" "$_event" \
    && git -C "$1" config --local --replace-all "$_name.command" "$_command"; then
    _shell_env_log INFO "installed the git pre-commit hook: $_command"
  else
    _shell_env_log WARN 'cannot write the git config; pre-commit hook not installed'
  fi
}


#------------------------------------------------------------------------------
# Main
#------------------------------------------------------------------------------
# The checkout this script is in, wherever the shell was started from.
_shell_env_root=$(
  builtin cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." &> /dev/null \
    && git rev-parse --show-toplevel 2> /dev/null
) || {
  _shell_env_log ERROR 'scripts/ is not inside a git checkout'
  return 1
}

_shell_env_set_id "$_shell_env_root"
_shell_env_git_hook "$_shell_env_root"

unset _shell_env_root
unset -f _shell_env_log _shell_env_set_id _shell_env_git_at_least \
  _shell_env_git_hook

# vim: filetype=bash
