#!/usr/bin/env bats
#
# home/.local/bin/tmux-pane-labels against a fake tmux whose list-windows
# returns what the test says.  What needs a real server (thresholds, panes,
# sessions) is in integration-tmux/tmux-pane-labels.bats.

load ../test_helper

setup() {
  unset LABELS_MIN_SUM LABELS_SOCKET
  make_stubs
  stub_tmux
  LABELS="$BIN_DIR/tmux-pane-labels"
  export LABELS_LOG="$BATS_TEST_TMPDIR/labels.log"
}


#------------------------------------------------------------------------------
# Tests
#------------------------------------------------------------------------------
@test 'a window that already has the right setting is not touched' {
  set_windows '@0 2 200 50 top' '@1 1 200 50 off'

  run "$LABELS"
  assert_success
  refute_tmux_called 'set-option'
}

@test 'a failed update does not stop the pass: the next window is still set' {
  set_windows '@0 2 200 50 off' '@1 2 200 50 off'

  FAKE_SET_FAILS='@0' run "$LABELS"
  assert_success
  assert_tmux_called 'set-option -w -t @0 pane-border-status top'
  assert_tmux_called 'set-option -w -t @1 pane-border-status top'
}

@test 'only a change that went through is logged' {
  set_windows '@0 2 200 50 off' '@1 2 200 50 off'

  FAKE_SET_FAILS='@0' run "$LABELS"
  assert_success
  run grep '^set ' "$LABELS_LOG"
  assert_output 'set @1 top 200x50'
}
