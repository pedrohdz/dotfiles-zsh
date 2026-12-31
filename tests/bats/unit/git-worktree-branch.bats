#!/usr/bin/env bats
#
# home/.local/bin/git-worktree-branch: adds a branch and its `@branch`
# worktree to an existing bare-layout project.  Real git; the project is
# built here by hand (not with git-worktree-clone) so that a fault in the
# other scripts cannot hide one in this one.  The script is run from the
# project directory, as in daily use.

load ../test_helper

setup() {
  BRANCH_SCRIPT="$BIN_DIR/git-worktree-branch"
  git_isolate
  make_origin "$BATS_TEST_TMPDIR/upstream"
  mkdir "$BATS_TEST_TMPDIR/proj"
  cd "$BATS_TEST_TMPDIR/proj"
  git clone --quiet --bare "$BATS_TEST_TMPDIR/upstream" .bare
  echo 'gitdir: .bare' > .git
  git config remote.origin.fetch '+refs/heads/*:refs/remotes/origin/*'
  git fetch --quiet origin
}


#------------------------------------------------------------------------------
# Tests
#------------------------------------------------------------------------------
@test 'a branch name is required' {
  run "$BRANCH_SCRIPT"
  assert_failure
  assert_output --partial 'Usage:'
}

@test 'the new branch starts at origin/main and gets an @ worktree' {
  run "$BRANCH_SCRIPT" feature
  assert_success
  assert_output --partial "Worktree 'feature' created"
  assert_dir_exists '@feature'
  run git -C '@feature' branch --show-current
  assert_output feature
  assert_equal "$(git -C '@feature' rev-parse HEAD)" \
    "$(git rev-parse origin/main)"
}

@test 'the base follows the default branch of the remote' {
  local _origin="$BATS_TEST_TMPDIR/trunk-upstream"
  make_origin "$_origin" trunk
  mkdir "$BATS_TEST_TMPDIR/trunk-proj"
  cd "$BATS_TEST_TMPDIR/trunk-proj"
  git clone --quiet --bare "$_origin" .bare
  echo 'gitdir: .bare' > .git
  git config remote.origin.fetch '+refs/heads/*:refs/remotes/origin/*'
  git fetch --quiet origin
  run "$BRANCH_SCRIPT" feature
  assert_success
  assert_equal "$(git -C '@feature' rev-parse HEAD)" \
    "$(git rev-parse origin/trunk)"
}

@test 'run from inside a worktree, the base is still the default branch' {
  "$BRANCH_SCRIPT" first
  git -C '@first' commit --quiet --allow-empty -m 'only on first'
  cd '@first'
  run "$BRANCH_SCRIPT" second
  assert_success
  assert_equal "$(git -C '@second' rev-parse HEAD)" \
    "$(git rev-parse origin/main)"
}

@test 'a tag named like the default branch does not change the base' {
  git tag main origin/main
  run "$BRANCH_SCRIPT" feature
  assert_success
  assert_equal "$(git -C '@feature' rev-parse HEAD)" \
    "$(git rev-parse origin/main)"
}

@test 'with a detached HEAD, an explicit base still works' {
  git update-ref --no-deref HEAD "$(git rev-parse origin/main)"
  run "$BRANCH_SCRIPT" feature origin/main
  assert_success
  assert_dir_exists '@feature'
}

@test 'with a detached HEAD and no base, it fails and says why' {
  git update-ref --no-deref HEAD "$(git rev-parse origin/main)"
  run "$BRANCH_SCRIPT" feature
  assert_failure
  assert_output --partial 'HEAD is not a branch'
  assert_not_exist '@feature'
}

@test 'a second argument picks the base' {
  git -C "$BATS_TEST_TMPDIR/upstream" branch base
  git -C "$BATS_TEST_TMPDIR/upstream" commit --quiet --allow-empty -m second
  git fetch --quiet origin
  run "$BRANCH_SCRIPT" feature origin/base
  assert_success
  assert_equal "$(git -C '@feature' rev-parse HEAD)" \
    "$(git rev-parse origin/base)"
}

@test 'the new branch does not track its base' {
  "$BRANCH_SCRIPT" feature
  run git -C '@feature' rev-parse --abbrev-ref 'feature@{upstream}'
  assert_failure
}

@test 'both worktree link files hold relative paths' {
  "$BRANCH_SCRIPT" feature
  assert_relative_links . '@feature'
}

@test 'an existing branch warns and still gets its worktree' {
  git branch feature origin/main
  run "$BRANCH_SCRIPT" feature
  assert_success
  assert_output --partial "WARNING - Branch 'feature' already exists."
  assert_dir_exists '@feature'
}

@test 'the worktree still works after the project directory is moved' {
  "$BRANCH_SCRIPT" feature
  cd "$BATS_TEST_TMPDIR"
  assert_worktree_survives_move proj '@feature'
}
