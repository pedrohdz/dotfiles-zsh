#!/usr/bin/env bats
#
# home/.local/bin/tmux-pane-labels against a real tmux server: which windows
# get pane-border-status "top" (more than one pane and width + height above
# LABELS_MIN_SUM, default 242) and which stay "off", and that a window is only
# touched when its state must change.  Every session is 200x50 (sum 250).
# The script's own LABELS_LOG records what it did.

load ../test_helper

setup() {
  start_tmux
  LABELS="$BIN_DIR/tmux-pane-labels"
  export LABELS_LOG="$BATS_TEST_TMPDIR/labels.log"
  unset LABELS_MIN_SUM LABELS_SOCKET
}

teardown() {
  stop_tmux
}


#------------------------------------------------------------------------------
# Helper functions
#------------------------------------------------------------------------------
# add_session <name>: another detached 200x50 session with one pane.
add_session() {
  tmux new-session -d -x 200 -y 50 -s "$1" 'sleep 30'
}

# split <target>: a second pane in the window, without changing the focus.
split() {
  tmux split-window -d -t "$1" 'sleep 30'
}

# border <target>: the window's pane-border-status, inherited values included.
border() {
  tmux show-options -A -w -v -t "$1" pane-border-status
}

# set_count: how many windows the script has changed so far.
set_count() {
  grep -c '^set ' "$LABELS_LOG" || true
}


#------------------------------------------------------------------------------
# Which windows get labels
#------------------------------------------------------------------------------
@test 'a window with one pane has no labels, however large' {
  new_session 'sleep 30'

  run "$LABELS"
  assert_success
  assert_equal "$(border t:0)" off
  assert_equal "$(set_count)" 0
}

@test 'a window with two panes above the threshold gets labels' {
  new_session 'sleep 30'
  split t:0

  run "$LABELS"
  assert_success
  assert_equal "$(border t:0)" top
  run grep '^set ' "$LABELS_LOG"
  assert_output 'set @0 top 200x50'
}

@test 'two panes in a window at the threshold, not above it, get no labels' {
  new_session 'sleep 30'
  split t:0

  LABELS_MIN_SUM=250 run "$LABELS"
  assert_success
  assert_equal "$(border t:0)" off
}

@test 'one column over the threshold is enough' {
  new_session 'sleep 30'
  split t:0

  LABELS_MIN_SUM=249 run "$LABELS"
  assert_success
  assert_equal "$(border t:0)" top
}

@test 'the default threshold is 242: a sum of 242 gets no labels, 243 does' {
  new_session 'sleep 30'
  split t:0

  tmux resize-window -t t:0 -x 121 -y 121
  run "$LABELS"
  assert_success
  assert_equal "$(border t:0)" off

  tmux resize-window -t t:0 -x 122 -y 121
  run "$LABELS"
  assert_success
  assert_equal "$(border t:0)" top
}

@test 'LABELS_MIN_SUM moves the threshold' {
  new_session 'sleep 30'
  split t:0

  LABELS_MIN_SUM=500 run "$LABELS"
  assert_success
  assert_equal "$(border t:0)" off
}


@test 'a LABELS_MIN_SUM with a leading zero is read as decimal, not octal' {
  new_session 'sleep 30'
  split t:0

  # Octal 0250 is 168, which would label the 250 window; decimal 250 does not.
  LABELS_MIN_SUM=0250 run "$LABELS"
  assert_success
  assert_equal "$(border t:0)" off
}

@test 'a LABELS_MIN_SUM that is not a number is refused before anything changes' {
  new_session 'sleep 30'
  split t:0

  LABELS_MIN_SUM=lots run --separate-stderr "$LABELS"
  assert_failure 1
  [[ $stderr == *'LABELS_MIN_SUM must be a number'* ]]
  assert_equal "$(border t:0)" off
}


#------------------------------------------------------------------------------
# Changing only what must change
#------------------------------------------------------------------------------
@test 'a second run changes nothing' {
  new_session 'sleep 30'
  split t:0

  run "$LABELS"
  run "$LABELS"
  assert_success
  assert_equal "$(set_count)" 1
  run grep -c '^run ' "$LABELS_LOG"
  assert_output 2
}

@test 'each call logs one run line with a timestamp' {
  new_session 'sleep 30'

  run "$LABELS"
  run head -n 1 "$LABELS_LOG"
  assert_output --regexp '^run [0-9]+\.[0-9]+$'
}

@test 'closing the second pane takes the labels away again' {
  new_session 'sleep 30'
  split t:0
  run "$LABELS"
  assert_equal "$(border t:0)" top

  tmux kill-pane -t "$(tmux list-panes -t t:0 -F '#{pane_id}' | tail -n 1)"
  run "$LABELS"
  assert_success
  assert_equal "$(border t:0)" off
  run grep '^set ' "$LABELS_LOG"
  assert_output $'set @0 top 200x50\nset @0 off 200x50'
}

@test 'a label left on a one-pane window is removed' {
  new_session 'sleep 30'
  tmux set-option -w -t t:0 pane-border-status top

  run "$LABELS"
  assert_success
  assert_equal "$(border t:0)" off
  assert_equal "$(set_count)" 1
}


#------------------------------------------------------------------------------
# Every window of every session
#------------------------------------------------------------------------------
@test 'each window in each session is judged on its own' {
  new_session 'sleep 30'
  split t:0
  tmux new-window -d -t t: 'sleep 30'
  add_session u
  add_session v
  split v:0

  run "$LABELS"
  assert_success
  assert_equal "$(border t:0)" top
  assert_equal "$(border t:1)" off
  assert_equal "$(border u:0)" off
  assert_equal "$(border v:0)" top
  assert_equal "$(set_count)" 2
}


#------------------------------------------------------------------------------
# Choosing the server
#------------------------------------------------------------------------------
@test 'LABELS_SOCKET picks a server by name and leaves the default alone' {
  tmux -L other -f /dev/null new-session -d -x 200 -y 50 -s o 'sleep 30'
  tmux -L other split-window -d -t o:0 'sleep 30'
  new_session 'sleep 30'
  split t:0

  LABELS_SOCKET=other run "$LABELS"
  assert_success
  run tmux -L other show-options -A -w -v -t o:0 pane-border-status
  assert_output top
  assert_equal "$(border t:0)" off
}
