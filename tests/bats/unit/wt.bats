#!/usr/bin/env bats
#
# home/.local/etc/zsh/config.d/800-worktree.zsh: the wt function.  It is a
# zsh function that changes directory, so each case runs it in a fresh
# `zsh -c` (with 800-dirring.zsh, which it needs) and prints the final
# directory.  Real git; the project is a bare clone with @main and @feature
# worktrees, as git-worktree-clone makes them.  The completion is not tested
# here (it needs an interactive zsh).

load ../test_helper

setup() {
  git_isolate
  make_origin "$BATS_TEST_TMPDIR/upstream"
  PROJ="$BATS_TEST_TMPDIR/proj"
  mkdir "$PROJ"
  git clone --quiet --bare "$BATS_TEST_TMPDIR/upstream" "$PROJ/.bare"
  echo 'gitdir: .bare' > "$PROJ/.git"
  git -C "$PROJ" worktree add --quiet '@main' main
  git -C "$PROJ" worktree add --quiet -b feature '@feature' main
  mkdir -p "$PROJ/@main/src/deep" "$PROJ/@feature/src/deep"
  mkdir -p "$PROJ/@main/only-main"
  CONFIG_DIR="$REPO_DIR/home/.local/etc/zsh/config.d"
}

# wt_from <dir> <wt arguments...>: run wt from <dir>, then print the
# directory it ends in.  The directory change is in the wt's own shell.
wt_from() {
  local _dir=$1
  shift
  run zsh -c '
    source "$1/800-dirring.zsh"
    source "$1/800-worktree.zsh"
    cd "$2" || exit 1
    shift 2
    wt "$@" || exit $?
    print -r -- "PWD=$PWD"
  ' zsh "$CONFIG_DIR" "$_dir" "$@"
}


#------------------------------------------------------------------------------
# Tests
#------------------------------------------------------------------------------
@test 'wt with no argument goes to @main, keeping the subdirectory' {
  wt_from "$PROJ/@feature/src/deep"
  assert_success
  assert_output --partial "PWD=$PROJ/@main/src/deep"
}

@test 'wt NAME goes to that worktree, with or without the @' {
  wt_from "$PROJ/@main/src" feature
  assert_success
  assert_output --partial "PWD=$PROJ/@feature/src"
  wt_from "$PROJ/@main/src" '@feature'
  assert_success
  assert_output --partial "PWD=$PROJ/@feature/src"
}

@test 'a subdirectory the target lacks falls back to its root' {
  wt_from "$PROJ/@main/only-main"  feature
  assert_success
  assert_output --partial 'going to its root'
  assert_output --partial "PWD=$PROJ/@feature"
}

@test 'from the root of a worktree it goes to the root of the other' {
  wt_from "$PROJ/@feature"
  assert_success
  assert_output --partial "PWD=$PROJ/@main"
}

@test '-r goes to the root of the target' {
  wt_from "$PROJ/@feature/src/deep" -r
  assert_success
  assert_output --partial "PWD=$PROJ/@main"
}

@test 'wt . goes to the root of the current worktree' {
  wt_from "$PROJ/@feature/src/deep" .
  assert_success
  assert_output --partial "PWD=$PROJ/@feature"
}

@test 'NAME/SUBDIR goes to that directory of the worktree' {
  wt_from "$PROJ/@feature" main/src/deep
  assert_success
  assert_output --partial "PWD=$PROJ/@main/src/deep"
}

@test 'NAME/SUBDIR fails when the directory does not exist' {
  wt_from "$PROJ/@feature/src" main/nope
  assert_failure
  assert_output --partial 'No such directory'
}

@test 'an unknown worktree fails' {
  wt_from "$PROJ/@main" nope
  assert_failure
  assert_output --partial 'No worktree named: nope'
}

@test 'it works from the project directory, which is not a worktree' {
  wt_from "$PROJ" feature
  assert_success
  assert_output --partial "PWD=$PROJ/@feature"
}

@test 'wt . fails outside a worktree' {
  wt_from "$PROJ" .
  assert_failure
  assert_output --partial 'Not in a worktree'
}

@test 'more than one argument is a usage error' {
  wt_from "$PROJ/@main" a b
  assert_failure 2
  assert_output --partial 'Usage:'
}
