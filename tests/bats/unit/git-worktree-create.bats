#!/usr/bin/env bats
#
# home/.local/bin/git-worktree-create: starts an empty project with the bare
# layout (`.bare`, a `.git` file, `@branch` worktrees).  Real git, in
# directories under $BATS_TEST_TMPDIR; nothing is faked.

load ../test_helper

setup() {
  CREATE="$BIN_DIR/git-worktree-create"
  git_isolate
  mkdir "$BATS_TEST_TMPDIR/work"
  cd "$BATS_TEST_TMPDIR/work"
}


#------------------------------------------------------------------------------
# Tests
#------------------------------------------------------------------------------
@test 'a project directory name is required' {
  run "$CREATE"
  assert_failure
  assert_output --partial 'Provide the project directory name'
}

@test 'the project gets a bare repository, a .git file and a main worktree' {
  run "$CREATE" proj
  assert_success
  assert_file_exists proj/.git
  assert_equal "$(cat proj/.git)" 'gitdir: .bare'
  assert_dir_exists proj/.bare
  assert_dir_exists 'proj/@main'
  run git -C proj/@main branch --show-current
  assert_output main
}

@test 'the default branch can be named' {
  run "$CREATE" proj trunk
  assert_success
  assert_dir_exists 'proj/@trunk'
  run git -C 'proj/@trunk' branch --show-current
  assert_output trunk
}

@test 'the bare repository HEAD names the default branch' {
  git config --file "$GIT_CONFIG_GLOBAL" init.defaultBranch master
  "$CREATE" proj trunk
  run git -C proj symbolic-ref HEAD
  assert_output refs/heads/trunk
}

@test 'both worktree link files hold relative paths' {
  "$CREATE" proj
  assert_relative_links proj '@main'
}

@test 'the repository carries worktree.useRelativePaths itself' {
  "$CREATE" proj
  run git -C proj config --local --get worktree.useRelativePaths
  assert_success
  assert_output true
}

@test 'the worktree still works after the project directory is moved' {
  "$CREATE" proj
  assert_worktree_survives_move proj '@main'
}
