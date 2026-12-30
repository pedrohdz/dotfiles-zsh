#!/usr/bin/env bats
#
# home/.local/bin/tmux-url-picker against a real tmux server.  The server is
# private to each test (see start_tmux in test_helper.bash), so the user's own
# tmux is never touched.  Only the parts that depend on tmux itself are here;
# the rest is in unit/tmux-url-picker.bats.

load ../test_helper

setup() {
  unset TMUX_URL_LINES
  make_stubs
  stub_fzf
  start_tmux
  PICKER="$BIN_DIR/tmux-url-picker"
}

teardown() {
  stop_tmux
}


#------------------------------------------------------------------------------
# Helper functions
#------------------------------------------------------------------------------
# pane_id: the id of the only pane in session t.
pane_id() {
  tmux list-panes -t t -F '#{pane_id}'
}


#------------------------------------------------------------------------------
# Tests
#------------------------------------------------------------------------------
@test 'a URL wrapped over several screen rows is copied in one piece' {
  local _url
  _url="https://example.com/$(printf 'a%.0s' {1..250})/end"
  new_session "printf '%s\\n' '$_url'; sleep 30"
  wait_for_pane '/end'

  run "$PICKER" "$(pane_id)"
  assert_success
  run tmux show-buffer
  assert_success
  assert_output "$_url"
}

@test 'with several URLs on the pane, the one fzf picks is in the buffer' {
  new_session \
    "printf '%s\\n' https://a.example/1 https://b.example/2; sleep 30"
  wait_for_pane 'b.example/2'

  FAKE_FZF_PICK=2 run "$PICKER" "$(pane_id)"
  assert_success
  run tmux show-buffer
  assert_output 'https://a.example/1'
}

@test 'a pane with no URL leaves the buffer empty' {
  new_session "echo nothing to see; sleep 30"
  wait_for_pane 'nothing to see'

  run "$PICKER" "$(pane_id)"
  assert_success
  run tmux show-buffer
  assert_failure
}

@test 'a pane id that does not exist is an error' {
  new_session 'sleep 30'

  run --separate-stderr "$PICKER" '%999'
  assert_failure 1
  [[ $stderr == *'Unable to read pane %999'* ]]
}
