#!/usr/bin/env bats
#
# home/.local/bin/nix-zsh: starts zsh in the nearest shell.nix or default.nix,
# from the current directory upward, and refuses to nest.  Real directory
# tree and real script; nix-shell is faked, because the real one would start
# a shell.  The fake logs its arguments and the directory it was started in.

load ../test_helper

setup() {
  NIX_ZSH="$BIN_DIR/nix-zsh"
  unset IN_NIX_SHELL
  make_stubs
  stub_nix_shell
  PROJECT="$BATS_TEST_TMPDIR/project"
  mkdir -p "$PROJECT/a/b/c"
}


#------------------------------------------------------------------------------
# Helper functions
#------------------------------------------------------------------------------
# stub_nix_shell: a nix-shell that logs "ARGS: <arguments>" and "PWD: <dir>"
# to $STATE/nix-shell.log.
stub_nix_shell() {
  cat > "$STUBS/nix-shell" <<'STUB'
#!/bin/sh
{
  echo "ARGS: $*"
  echo "PWD: $PWD"
} >> "$STATE/nix-shell.log"
STUB
  chmod +x "$STUBS/nix-shell"
  : > "$STATE/nix-shell.log"
}

# nix_shell_log: what the fake nix-shell recorded.
nix_shell_log() {
  cat "$STATE/nix-shell.log"
}


#------------------------------------------------------------------------------
# Tests
#------------------------------------------------------------------------------
@test 'a shell.nix in the current directory is used, running zsh' {
  touch "$PROJECT/shell.nix"
  cd "$PROJECT"
  run "$NIX_ZSH"
  assert_success
  assert_equal "$(nix_shell_log | sed -n 1p)" \
    "ARGS: $PROJECT/shell.nix --run zsh"
}

@test 'from a subdirectory it finds the shell.nix above and stays there' {
  touch "$PROJECT/shell.nix"
  cd "$PROJECT/a/b/c"
  run "$NIX_ZSH"
  assert_success
  assert_equal "$(nix_shell_log | sed -n 1p)" \
    "ARGS: $PROJECT/shell.nix --run zsh"
  assert_equal "$(nix_shell_log | sed -n 2p)" "PWD: $PROJECT/a/b/c"
}

@test 'the nearest shell.nix wins over one further up' {
  touch "$PROJECT/shell.nix" "$PROJECT/a/shell.nix"
  cd "$PROJECT/a/b/c"
  run "$NIX_ZSH"
  assert_success
  assert_equal "$(nix_shell_log | sed -n 1p)" \
    "ARGS: $PROJECT/a/shell.nix --run zsh"
}

@test 'default.nix is used when there is no shell.nix' {
  touch "$PROJECT/default.nix"
  cd "$PROJECT/a"
  run "$NIX_ZSH"
  assert_success
  assert_equal "$(nix_shell_log | sed -n 1p)" \
    "ARGS: $PROJECT/default.nix --run zsh"
}

@test 'shell.nix is preferred over default.nix in the same directory' {
  touch "$PROJECT/shell.nix" "$PROJECT/default.nix"
  cd "$PROJECT"
  run "$NIX_ZSH"
  assert_success
  assert_equal "$(nix_shell_log | sed -n 1p)" \
    "ARGS: $PROJECT/shell.nix --run zsh"
}

@test 'extra arguments go to nix-shell, before --run' {
  touch "$PROJECT/shell.nix"
  cd "$PROJECT"
  run "$NIX_ZSH" --pure
  assert_success
  assert_equal "$(nix_shell_log | sed -n 1p)" \
    "ARGS: $PROJECT/shell.nix --pure --run zsh"
}

@test 'no shell.nix or default.nix anywhere is an error' {
  cd "$PROJECT/a"
  run "$NIX_ZSH"
  assert_failure 1
  assert_output --partial 'FATAL - No shell.nix or default.nix'
  assert_equal "$(nix_shell_log)" ''
}

@test 'inside a nix-shell it refuses to nest, and starts nothing' {
  touch "$PROJECT/shell.nix"
  cd "$PROJECT"
  IN_NIX_SHELL=impure run "$NIX_ZSH"
  assert_failure 1
  assert_output --partial 'Already in a nix-shell'
  assert_equal "$(nix_shell_log)" ''
}

@test '--help prints the usage and starts nothing' {
  run "$NIX_ZSH" --help
  assert_success
  assert_output --partial 'Usage:'
  assert_equal "$(nix_shell_log)" ''
}
