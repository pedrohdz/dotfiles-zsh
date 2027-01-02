#! /usr/bin/env zsh

_SCRIPT_DIR=$(cd "$(dirname "${(%):-%x}")" && pwd)
source "$_SCRIPT_DIR/ztester.zsh"


#------------------------------------------------------------------------------
# Setup
#------------------------------------------------------------------------------
# session-exec runs inside agent-vault run. Each test starts it under env(1)
# with a chosen SSL_CERT_FILE and NIX_SSL_CERT_FILE, and has it run a small sh
# script that prints what the command sees.
_REPO_HOME="$(cd "$_SCRIPT_DIR/../../home" && pwd)"
_SESSION_EXEC="$_REPO_HOME/.local/lib/agent-vault-wrapper/session-exec"

# lines [LINE...]: the lines joined with a trailing newline, in REPLY.
lines() {
  REPLY="$(printf '%s\n' "$@")"$'\n'
}

# sx [ENV_ARG...] -- COMMAND [ARGS...]: session-exec under env(1). Start from
# an environment without either variable, so the test sets exactly what it
# wants.
sx() {
  local _env=()
  while [[ "$1" != -- ]]; do
    _env+=("$1")
    shift
  done
  shift
  run_capture env -u SSL_CERT_FILE -u NIX_SSL_CERT_FILE \
    "${_env[@]}" "$_SESSION_EXEC" "$@"
}

# What the command prints for NIX_SSL_CERT_FILE: its value, or "unset".
_show_nix=(sh -c 'printf "%s\n" "${NIX_SSL_CERT_FILE-unset}"')


#------------------------------------------------------------------------------
# NIX_SSL_CERT_FILE follows SSL_CERT_FILE
#------------------------------------------------------------------------------
() {
  test_description "SSL_CERT_FILE set: it replaces the existing NIX_SSL_CERT_FILE"

  sx SSL_CERT_FILE=/proxy/ca.pem NIX_SSL_CERT_FILE=/etc/system.crt \
    -- "${_show_nix[@]}"

  assert_run_succeeded
  lines /proxy/ca.pem
  assert_run_stdout_equals "$REPLY"
}

() {
  test_description "SSL_CERT_FILE set, NIX_SSL_CERT_FILE not: it is set"

  sx SSL_CERT_FILE=/proxy/ca.pem -- "${_show_nix[@]}"

  assert_run_succeeded
  lines /proxy/ca.pem
  assert_run_stdout_equals "$REPLY"
}

() {
  test_description "A path with spaces is kept whole"

  sx "SSL_CERT_FILE=/my proxy/ca file.pem" -- "${_show_nix[@]}"

  assert_run_succeeded
  lines "/my proxy/ca file.pem"
  assert_run_stdout_equals "$REPLY"
}

() {
  test_description "SSL_CERT_FILE unset: NIX_SSL_CERT_FILE is left alone"

  sx NIX_SSL_CERT_FILE=/etc/system.crt -- "${_show_nix[@]}"

  assert_run_succeeded
  lines /etc/system.crt
  assert_run_stdout_equals "$REPLY"
}

() {
  test_description "SSL_CERT_FILE empty: NIX_SSL_CERT_FILE is left alone"

  sx SSL_CERT_FILE= NIX_SSL_CERT_FILE=/etc/system.crt -- "${_show_nix[@]}"

  assert_run_succeeded
  lines /etc/system.crt
  assert_run_stdout_equals "$REPLY"
}

() {
  test_description "Neither set: NIX_SSL_CERT_FILE stays unset, not empty"

  sx -- "${_show_nix[@]}"

  assert_run_succeeded
  lines unset
  assert_run_stdout_equals "$REPLY"
}


#------------------------------------------------------------------------------
# The command runs as given
#------------------------------------------------------------------------------
() {
  test_description "Arguments pass through unchanged, spaces and all"

  sx SSL_CERT_FILE=/proxy/ca.pem \
    -- sh -c 'printf "[%s]\n" "$@"' sh "a b" "" c

  assert_run_succeeded
  lines "[a b]" "[]" "[c]"
  assert_run_stdout_equals "$REPLY"
}

() {
  test_description "The command's exit status is the exit status"

  sx SSL_CERT_FILE=/proxy/ca.pem -- sh -c 'exit 7'

  if [[ $run_return_code -eq 7 ]]; then
    pass 'Exit code 7.'
  else
    fail 'Expected exit code 7, got %d.' "$run_return_code"
  fi
}

() {
  test_description "The command replaces session-exec: it runs as the same process"

  sx SSL_CERT_FILE=/proxy/ca.pem -- sh -c 'printf "%s\n" "$PPID"'

  assert_run_succeeded
  # Run under env(1) from run_capture, which also execs: the command's parent
  # is the test's own shell, not an extra session-exec process in between.
  if [[ "${run_stdout_lines[1]}" == "$$" ]]; then
    pass 'No extra process between the caller and the command.'
  else
    fail 'Expected parent %s, got %s.' "$$" "${run_stdout_lines[1]}"
  fi
}


#------------------------------------------------------------------------------
# Finalize
#------------------------------------------------------------------------------
finalize_tests
