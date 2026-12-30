#!/usr/bin/env bats
#
# scripts/safe-rm.sh: what it removes and what it refuses.  Real rm, in
# directories under $BATS_TEST_TMPDIR; nothing is faked.  Each refusal test
# also checks that a bystander next to the target survived.

load ../test_helper

setup() {
  SAFE_RM="$REPO_DIR/scripts/safe-rm.sh"
  unset SAFE_RM_DIR
  cd "$BATS_TEST_TMPDIR"
  mkdir -p work/target work/bystander
  cd work
  touch target/file bystander/file
}


#------------------------------------------------------------------------------
# Helper functions
#------------------------------------------------------------------------------
# refused <name> <text>: the script fails with <text>, and removes nothing.
refused() {
  SAFE_RM_DIR="$1" run "$SAFE_RM"
  assert_failure 1
  assert_output --partial "$2"
  assert_file_exists target/file
  assert_file_exists bystander/file
}


#------------------------------------------------------------------------------
# What is removed
#------------------------------------------------------------------------------
@test 'a directory is removed with what is in it, and its neighbours stay' {
  SAFE_RM_DIR=target run "$SAFE_RM"
  assert_success
  assert_output --partial ":: removing 'target'"
  assert_not_exist target
  assert_file_exists bystander/file
}

@test 'a nested path and a trailing slash are fine' {
  mkdir -p target/deep/er
  SAFE_RM_DIR=target/deep/ run "$SAFE_RM"
  assert_success
  assert_not_exist target/deep
  assert_file_exists target/file
}

@test 'a name that does not exist is not an error' {
  SAFE_RM_DIR=nothing-here run "$SAFE_RM"
  assert_success
}

@test 'a name starting with a dash is a name, not an option' {
  mkdir -- ./-rf
  SAFE_RM_DIR=-rf run "$SAFE_RM"
  assert_success
  assert_not_exist ./-rf
  assert_file_exists target/file
}

@test 'a glob character is a name, not a pattern' {
  mkdir -- './*'
  SAFE_RM_DIR='*' run "$SAFE_RM"
  assert_success
  assert_not_exist './*'
  assert_file_exists target/file
  assert_file_exists bystander/file
}

@test 'an apostrophe and shell syntax in a name are only characters' {
  local _name="a';echo>pwned;#"

  mkdir -- "$_name"
  SAFE_RM_DIR="$_name" run "$SAFE_RM"
  assert_success
  assert_not_exist "$_name"
  assert_not_exist pwned
}

@test 'a symlink is removed and what it points to is not' {
  ln -s target link
  SAFE_RM_DIR=link run "$SAFE_RM"
  assert_success
  assert_not_exist link
  assert_file_exists target/file
}

@test 'a symlink with a trailing slash is removed, not what it points to' {
  ln -s target link
  SAFE_RM_DIR=link/ run "$SAFE_RM"
  assert_success
  assert_output --partial ":: removing 'link'"
  assert_not_exist link
  assert_file_exists target/file
}

@test 'a single dot inside a name is fine' {
  mkdir -p .cache/x
  SAFE_RM_DIR=.cache run "$SAFE_RM"
  assert_success
  assert_not_exist .cache
}


#------------------------------------------------------------------------------
# What is refused
#------------------------------------------------------------------------------
@test 'a symlink in the middle of the path is refused, and nothing outside goes' {
  mkdir -p outside/cache
  touch outside/cache/precious
  ln -s ../outside work-link
  mv work-link target/link
  refused target/link/cache "'target/link' is a symlink"
  assert_file_exists outside/cache/precious
}

@test 'a symlink higher up in a deeper path is refused too' {
  mkdir -p outside/a/b
  touch outside/a/b/precious
  ln -s ../outside target/link
  refused target/link/a/b "'target/link' is a symlink"
  assert_file_exists outside/a/b/precious
}

@test 'a symlink to a file in the middle of a path is refused' {
  ln -s file target/flink
  refused target/flink/x "'target/flink' is a symlink"
}

@test 'a missing SAFE_RM_DIR is refused' {
  run "$SAFE_RM"
  assert_failure 1
  assert_output --partial 'the name is empty'
}

@test 'an empty name is refused' {
  refused '' 'the name is empty'
}

@test 'a blank name is refused' {
  refused '   ' 'the name is empty'
}

@test 'a name of more than one word is refused, even if one word is fine' {
  refused 'target bystander' 'more than one word'
}

@test 'a tab or a newline makes more than one word' {
  refused $'target\tbystander' 'more than one word'
  refused $'target\nbystander' 'more than one word'
}

@test 'an absolute path is refused' {
  refused "$PWD/target" 'the path is absolute'
  refused / 'the path is absolute'
}

@test 'a dot is refused, in any spelling' {
  refused . "a '.' component"
  refused ./ "a '.' component"
  refused ./. "a '.' component"
  refused target/. "a '.' component"
  refused target/./x "a '.' component"
}

@test 'dot-dot is refused anywhere in the name' {
  refused .. "contains '..'"
  refused ../work "contains '..'"
  refused target/../bystander "contains '..'"
  refused target/.. "contains '..'"
  refused 'a..b' "contains '..'"
}

@test 'the refusal names the value it refused' {
  SAFE_RM_DIR=/etc run "$SAFE_RM"
  assert_output --partial "Refusing to remove '/etc'"
}
