# shellcheck shell=bash
#
# Shared setup for the tests under tests/bats (load it with
# `load ../test_helper`).  unit/ runs against fakes and starts no tmux;
# integration-tmux/ starts a private tmux server.

bats_require_minimum_version 1.5.0
bats_load_library bats-support
bats_load_library bats-assert
bats_load_library bats-file

REPO_DIR="$(builtin cd -- "$(dirname -- "${BASH_SOURCE[0]}")/../.." &> /dev/null && pwd)"
# shellcheck disable=SC2034  # Used by the .bats files that load this helper.
BIN_DIR="$REPO_DIR/home/.local/bin"


#------------------------------------------------------------------------------
# Fakes
#------------------------------------------------------------------------------
# make_stubs: STUBS (first on PATH) and STATE (what the fakes record) inside
# the test's own temp directory.  The fakes read STATE from the environment.
make_stubs() {
  STUBS="$BATS_TEST_TMPDIR/stubs"
  STATE="$BATS_TEST_TMPDIR/state"
  mkdir -p "$STUBS" "$STATE"
  export STATE
  PATH="$STUBS:$PATH"
}

# stub_tmux: a tmux that logs every call (arguments joined by spaces) to
# $STATE/tmux.log.  capture-pane prints $STATE/pane.txt (or fails if
# FAKE_CAPTURE_FAILS is set), load-buffer saves its input to $STATE/buffer,
# list-windows prints $STATE/windows.txt, set-option fails for any window id
# listed in FAKE_SET_FAILS, and everything else does nothing.
stub_tmux() {
  cat > "$STUBS/tmux" <<'STUB'
#!/bin/sh
printf '%s\n' "$*" >> "$STATE/tmux.log"
case "$1" in
  capture-pane)
    [ -z "${FAKE_CAPTURE_FAILS:-}" ] || exit 1
    cat "$STATE/pane.txt" ;;
  load-buffer) cat > "$STATE/buffer" ;;
  list-windows) cat "$STATE/windows.txt" ;;
  set-option)
    case " ${FAKE_SET_FAILS:-} " in *" $4 "*) exit 1 ;; esac ;;
esac
exit 0
STUB
  chmod +x "$STUBS/tmux"
  : > "$STATE/tmux.log"
}

# stub_fzf: an fzf that records its arguments ($STATE/fzf.args) and input
# ($STATE/fzf.in).  It exits with FAKE_FZF_STATUS (default 0); on 0 it prints
# line FAKE_FZF_PICK (default 1) of its input.
stub_fzf() {
  cat > "$STUBS/fzf" <<'STUB'
#!/bin/sh
echo "$*" > "$STATE/fzf.args"
cat > "$STATE/fzf.in"
status=${FAKE_FZF_STATUS:-0}
[ "$status" -eq 0 ] || exit "$status"
sed -n "${FAKE_FZF_PICK:-1}p" "$STATE/fzf.in"
STUB
  chmod +x "$STUBS/fzf"
}

# set_pane_text <text>: what the fake tmux's capture-pane returns.
set_pane_text() {
  printf '%s\n' "$1" > "$STATE/pane.txt"
}

# set_windows <line>...: what the fake tmux's list-windows returns, one
# window per argument: "<id> <panes> <width> <height> <pane-border-status>".
set_windows() {
  printf '%s\n' "$@" > "$STATE/windows.txt"
}

# path_without_fzf: a PATH with only the tools the picker and the fake tmux
# need, and no fzf.
path_without_fzf() {
  local _dir="$BATS_TEST_TMPDIR/nofzf"
  local _tool
  mkdir -p "$_dir"
  for _tool in bash cat grep awk tac; do
    ln -sf "$(command -v "$_tool")" "$_dir/$_tool"
  done
  ln -sf "$STUBS/tmux" "$_dir/tmux"
  echo "$_dir"
}

# assert_tmux_called <text> / refute_tmux_called <text>: whether the fake
# tmux's log has a line containing <text> (fixed string).
assert_tmux_called() {
  grep -qF -- "$1" "$STATE/tmux.log" \
    || fail "tmux was not called with: $1
log:
$(cat "$STATE/tmux.log")"
}

refute_tmux_called() {
  ! grep -qF -- "$1" "$STATE/tmux.log" \
    || fail "tmux was called with: $1
log:
$(cat "$STATE/tmux.log")"
}


#------------------------------------------------------------------------------
# Real git, isolated
#------------------------------------------------------------------------------
# git_isolate: git reads only a config file inside the test's temp directory,
# and no repository leaks in from the environment.  The config sets an
# identity and `main` as the initial branch, and deliberately leaves
# worktree.useRelativePaths unset.
git_isolate() {
  unset GIT_DIR GIT_WORK_TREE GIT_INDEX_FILE
  export GIT_CONFIG_SYSTEM=/dev/null
  export GIT_CONFIG_GLOBAL="$BATS_TEST_TMPDIR/gitconfig"
  git config --file "$GIT_CONFIG_GLOBAL" user.name 'Test User'
  git config --file "$GIT_CONFIG_GLOBAL" user.email 'test@example.com'
  git config --file "$GIT_CONFIG_GLOBAL" init.defaultBranch main
}

# make_origin <dir> [branch]: a repository on <branch> (default main) with one
# commit, to clone from.
make_origin() {
  git init --quiet --initial-branch="${2:-main}" "$1"
  git -C "$1" commit --quiet --allow-empty --message 'first'
}

# assert_relative_links <project> <worktree>: both link files of <worktree>
# (a directory name inside <project>) hold relative paths: the worktree's
# `.git` file and the matching `gitdir` file in the bare repository.
assert_relative_links() {
  local _project=$1 _worktree=$2
  local _dotgit _admin
  _dotgit=$(sed -n 's/^gitdir: //p' "$_project/$_worktree/.git")
  [[ -n $_dotgit ]] || fail "no gitdir line in $_project/$_worktree/.git"
  [[ $_dotgit != /* ]] || fail "absolute path in .git file: $_dotgit"
  _admin=$(cat "$_project/.bare/worktrees/$_worktree/gitdir")
  [[ -n $_admin ]] || fail "empty gitdir file for $_worktree"
  [[ $_admin != /* ]] || fail "absolute path in worktrees gitdir: $_admin"
}

# assert_worktree_survives_move <project> <worktree>: moves <project> to a new
# name and checks that git still works in <worktree> and calls no worktree
# prunable.
assert_worktree_survives_move() {
  local _moved="$1-moved"
  mv "$1" "$_moved"
  git -C "$_moved/$2" status --short
  run git -C "$_moved" worktree list --porcelain
  assert_success
  refute_output --partial prunable
}


#------------------------------------------------------------------------------
# A real, private tmux server
#------------------------------------------------------------------------------
# start_tmux: points every tmux call in the test (and in the scripts it runs)
# at a server of its own, never the user's.  TMUX is unset so a test run from
# inside tmux cannot reach the outer server, and the socket directory is
# short because unix socket paths are limited to about 100 characters.
# Pair with `teardown() { stop_tmux; }`.
start_tmux() {
  unset TMUX
  TMUX_TEST_DIR="$(mktemp --directory /tmp/bats-tmux.XXXXXX)"
  export TMUX_TMPDIR="$TMUX_TEST_DIR"
  [[ -z ${TMUX:-} ]] || fail "TMUX is set: refusing to touch a real server"
}

# new_session <command>: a detached 200x50 session "t" running <command>,
# started without the user's tmux.conf.
new_session() {
  tmux -f /dev/null new-session -d -x 200 -y 50 -s t "$1"
}

# wait_for_pane <text>: waits up to five seconds for <text> in session t.
wait_for_pane() {
  local _i
  for _i in $(seq 50); do
    tmux capture-pane -J -p -t t | grep -qF -- "$1" && return 0
    sleep 0.1
  done
  fail "timed out waiting for pane text: $1"
}

# stop_tmux: kills every server in the private directory (the default socket
# and any started with -L) and removes it.  Does nothing if start_tmux never
# ran.
stop_tmux() {
  local _socket
  [[ -n ${TMUX_TEST_DIR:-} ]] || return 0
  for _socket in "$TMUX_TEST_DIR"/tmux-*/*; do
    [[ -S $_socket ]] || continue
    tmux -S "$_socket" kill-server 2> /dev/null || true
  done
  rm -rf "$TMUX_TEST_DIR"
}
