#!/usr/bin/env bats
#
# home/.profile, ssh_agent_start: uses the SSH agent that sshd forwards into
# a login, and otherwise starts (or reuses) a local ssh-agent.  Everything is
# real: the profile is sourced by `sh` in a scratch HOME, and the agents are
# real ssh-agent processes.  A forwarded agent is made by starting one and
# leaving SSH_AGENT_PID out of the login's environment, as sshd does.  The
# socket names cover both layouts: ~/.ssh/agent/s.*.sshd.* (OpenSSH 10.1 and
# later) and /tmp/ssh-*/agent.* (older).  Not covered: sshd itself, and tmux
# panes that keep a stale SSH_AUTH_SOCK.
#
# The scratch HOME is a short directory under /tmp, not $BATS_TEST_TMPDIR: a
# Unix socket path is limited to about 108 characters and the agent's sockets
# would not fit under the long bats path.  It is removed in teardown.
#
# PROFILE_FILE overrides the profile under test, to check a guard against a
# scratch copy with the guard removed.

load ../test_helper

setup() {
  PROFILE_FILE="${PROFILE_FILE:-$REPO_DIR/home/.profile}"
  HOME_DIR=$(mktemp --directory /tmp/sshagent.XXXXXX)
  mkdir -p "$HOME_DIR/.ssh/agent"
  chmod 0700 "$HOME_DIR/.ssh" "$HOME_DIR/.ssh/agent"
  cp "$PROFILE_FILE" "$HOME_DIR/.profile"
  AGENT_PIDS=()
}

teardown() {
  local _pid
  for _pid in "${AGENT_PIDS[@]}"; do
    kill "$_pid" 2> /dev/null || true
  done
  # The agent that the profile starts, if any.
  if [[ -f $HOME_DIR/.ssh/agent-environment ]]; then
    _pid=$(sed -n 's/^SSH_AGENT_PID=\([0-9]*\);.*/\1/p' \
      "$HOME_DIR/.ssh/agent-environment")
    [[ -z $_pid ]] || kill "$_pid" 2> /dev/null || true
  fi
  rm -rf "$HOME_DIR"
}


#------------------------------------------------------------------------------
# Helper functions
#------------------------------------------------------------------------------
# start_forwarded <socket>: a real agent holding one key, listening on
# <socket>.  Sets FWD_SOCK.  It has a pid, but no login gets it.
start_forwarded() {
  FWD_SOCK=$1
  mkdir -p "$(dirname "$FWD_SOCK")"
  ssh-keygen -q -t ed25519 -N '' -f "$HOME_DIR/key"
  local _pid
  _pid=$(ssh-agent -a "$FWD_SOCK" | sed -n 's/^SSH_AGENT_PID=\([0-9]*\);.*/\1/p')
  AGENT_PIDS+=("$_pid")
  SSH_AUTH_SOCK=$FWD_SOCK ssh-add -q "$HOME_DIR/key"
}

# login [VAR=value...]: source the profile in a clean environment, as sshd
# hands it to a login, then print the agent variables that result.
login() {
  run env -i HOME="$HOME_DIR" PATH="$PATH" NIX_PROFILES=skip "$@" \
    sh -c '. "$HOME/.profile"
           echo "SOCK=${SSH_AUTH_SOCK-}"
           echo "PID=${SSH_AGENT_PID-}"'
}

# var_of <name>: the value of SOCK or PID in the last login's output.
var_of() {
  sed -n "s/^$1=//p" <<< "$output"
}

# lists_key <socket>: the agent behind <socket> holds the key.
lists_key() {
  SSH_AUTH_SOCK=$1 ssh-add -l | grep -q ED25519
}


#------------------------------------------------------------------------------
# A forwarded agent
#------------------------------------------------------------------------------
@test 'forwarded, OpenSSH 10.1 socket name: used as is, no local agent' {
  start_forwarded "$HOME_DIR/.ssh/agent/s.abc123.sshd.xyz789"
  login SSH_CONNECTION='10.0.0.1 5000 10.0.0.2 22' SSH_AUTH_SOCK="$FWD_SOCK"
  assert_success
  assert_output --partial 'forwarded'
  assert_equal "$(var_of SOCK)" "$FWD_SOCK"
  assert_equal "$(var_of PID)" ''
  assert_file_not_exists "$HOME_DIR/.ssh/agent-environment"
}

@test 'forwarded, older socket name under /tmp/ssh-*/agent.*: same' {
  start_forwarded "$HOME_DIR/ssh-AbCdEf/agent.4242"
  login SSH_CONNECTION='10.0.0.1 5000 10.0.0.2 22' SSH_AUTH_SOCK="$FWD_SOCK"
  assert_success
  assert_output --partial 'forwarded'
  assert_equal "$(var_of SOCK)" "$FWD_SOCK"
  assert_file_not_exists "$HOME_DIR/.ssh/agent-environment"
}

@test 'forwarded: the keys of the forwarded agent are still usable' {
  start_forwarded "$HOME_DIR/.ssh/agent/s.abc123.sshd.xyz789"
  login SSH_CONNECTION='10.0.0.1 5000 10.0.0.2 22' SSH_AUTH_SOCK="$FWD_SOCK"
  assert_success
  lists_key "$(var_of SOCK)"
}

@test 'forwarded after a local agent exists: the forwarded one wins' {
  login
  assert_output --partial 'started'
  local _local_sock
  _local_sock=$(var_of SOCK)
  start_forwarded "$HOME_DIR/.ssh/agent/s.abc123.sshd.xyz789"
  login SSH_CONNECTION='10.0.0.1 5000 10.0.0.2 22' SSH_AUTH_SOCK="$FWD_SOCK"
  assert_success
  assert_output --partial 'forwarded'
  assert_equal "$(var_of SOCK)" "$FWD_SOCK"
  refute [ "$(var_of SOCK)" = "$_local_sock" ]
  lists_key "$(var_of SOCK)"
}


#------------------------------------------------------------------------------
# No forwarding: a local agent
#------------------------------------------------------------------------------
@test 'no forwarding: a local agent is started and recorded' {
  login
  assert_success
  assert_output --partial 'started'
  assert_file_exists "$HOME_DIR/.ssh/agent-environment"
  [[ -n $(var_of SOCK) ]]
  [[ -n $(var_of PID) ]]
  SSH_AUTH_SOCK=$(var_of SOCK) ssh-add -l || [[ $? -eq 1 ]]
}

@test 'a second login reuses the local agent' {
  login
  local _sock _pid
  _sock=$(var_of SOCK)
  _pid=$(var_of PID)
  login
  assert_success
  assert_output --partial 'running'
  assert_equal "$(var_of SOCK)" "$_sock"
  assert_equal "$(var_of PID)" "$_pid"
}

@test 'a login over ssh without forwarding also uses the local agent' {
  login SSH_CONNECTION='10.0.0.1 5000 10.0.0.2 22'
  assert_success
  assert_output --partial 'started'
  login SSH_CONNECTION='10.0.0.1 5001 10.0.0.2 22'
  assert_output --partial 'running'
}


#------------------------------------------------------------------------------
# Guards
#------------------------------------------------------------------------------
@test 'a socket that is not there is not a forwarded agent' {
  login SSH_CONNECTION='10.0.0.1 5000 10.0.0.2 22' \
    SSH_AUTH_SOCK="$HOME_DIR/.ssh/agent/s.abc123.sshd.gone"
  assert_success
  assert_output --partial 'started'
  refute_output --partial 'forwarded'
}

@test 'an agent with a pid is local, even inside an ssh login' {
  login
  local _sock _pid
  _sock=$(var_of SOCK)
  _pid=$(var_of PID)
  login SSH_CONNECTION='10.0.0.1 5000 10.0.0.2 22' \
    SSH_AUTH_SOCK="$_sock" SSH_AGENT_PID="$_pid"
  assert_success
  assert_output --partial 'running'
  refute_output --partial 'forwarded'
}
