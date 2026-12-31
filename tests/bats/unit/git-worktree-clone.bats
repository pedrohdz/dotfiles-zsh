#!/usr/bin/env bats
#
# home/.local/bin/git-worktree-clone: clones a repository into the bare
# layout with a worktree for the default branch.  Real git; the "remote" is a
# local repository under $BATS_TEST_TMPDIR, so nothing touches the network.

load ../test_helper

setup() {
  CLONE="$BIN_DIR/git-worktree-clone"
  git_isolate
  make_origin "$BATS_TEST_TMPDIR/origin/upstream"
  mkdir "$BATS_TEST_TMPDIR/work"
  cd "$BATS_TEST_TMPDIR/work"
  ORIGIN="$BATS_TEST_TMPDIR/origin/upstream"
}


#------------------------------------------------------------------------------
# Tests
#------------------------------------------------------------------------------
@test 'a repository URI is required' {
  run "$CLONE"
  assert_failure
  assert_output --partial 'Provide the URI'
}

@test 'the project is named after the URI and has a default branch worktree' {
  run "$CLONE" "$ORIGIN"
  assert_success
  assert_equal "$(cat upstream/.git)" 'gitdir: .bare'
  assert_dir_exists upstream/.bare
  assert_dir_exists 'upstream/@main'
  run git -C 'upstream/@main' branch --show-current
  assert_output main
}

@test 'a trailing slash on the URI does not change the project name' {
  run "$CLONE" "$ORIGIN/"
  assert_success
  assert_dir_exists 'upstream/@main'
}

@test 'the default branch tracks origin' {
  "$CLONE" "$ORIGIN"
  run git -C 'upstream/@main' rev-parse --abbrev-ref 'main@{upstream}'
  assert_success
  assert_output origin/main
}

@test 'all remote branches are fetched, so origin/<branch> resolves' {
  git -C "$ORIGIN" branch other
  "$CLONE" "$ORIGIN"
  run git -C upstream rev-parse --verify --quiet refs/remotes/origin/other
  assert_success
}

@test 'both worktree link files hold relative paths' {
  "$CLONE" "$ORIGIN"
  assert_relative_links upstream '@main'
}

@test 'the repository carries worktree.useRelativePaths itself' {
  "$CLONE" "$ORIGIN"
  run git -C upstream config --local --get worktree.useRelativePaths
  assert_success
  assert_output true
}

@test 'the worktree still works after the project directory is moved' {
  "$CLONE" "$ORIGIN"
  assert_worktree_survives_move upstream '@main'
}
