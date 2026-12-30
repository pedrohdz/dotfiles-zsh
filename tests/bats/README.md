# BATS tests

Tests for the shell scripts in `home/.local/bin`.  `bats` and its libraries
(`bats-support`, `bats-assert`, `bats-file`) come from `shell.nix`, so run
inside `nix-shell`.

## The two directories

| Directory | Starts a tmux server? | Run with |
|---|---|---|
| `unit/` | No.  Scripts run against a fake `tmux` and `fzf` on `PATH`. | `bats -r tests/bats/unit` |
| `integration-tmux/` | Yes, a private one per test.  Only `fzf` is faked. | `bats -r tests/bats/integration-tmux` |

`-r` is needed: without it bats reads only files directly in the directory it
is given.

Both directories can hold a file for the same script (for example
`tmux-url-picker.bats`).  Put a test in `unit/` unless it depends on tmux's own
behaviour, such as `capture-pane -J` joining wrapped lines or what
`list-windows` reports.  A script that is all tmux logic (`tmux-pane-labels`)
has only an `integration-tmux/` file.

## For agents

**Do not run `integration-tmux/`.**  Agent sessions in this repo are denied
`tmux` commands, and starting a tmux server through `bats`, `make` or a script
is the same action by another route.  Run `unit/` yourself, write
`integration-tmux/` tests, and ask the user to run them and paste the output.

## Writing tests

- `test_helper.bash` has the shared setup.  Start a test file with
  `load ../test_helper`.
- Everything a test writes goes under `$BATS_TEST_TMPDIR`.
- `make_stubs`, `stub_tmux` and `stub_fzf` put fakes first on `PATH`.  They
  log calls to `$STATE` and read their answers from `FAKE_*` variables; see the
  comments in the helper.
- Tests that need tmux call `start_tmux` in `setup()` and `stop_tmux` in
  `teardown()`.  `start_tmux` unsets `TMUX` and points `TMUX_TMPDIR` at a short
  directory of its own, so no test can reach a real server.  Start sessions
  with `new_session` (it passes `-f /dev/null`) and wait for output with
  `wait_for_pane`, never with a fixed `sleep`.
- Name tests as sentences that say what happens, and drive scripts only
  through their command line and environment, never by reading their source.
- A guard that cannot be seen from the outside, such as `display-message -l`
  keeping a `#(command)` in a URL from running, gets a test that fails when the
  guard is removed.  Check that it does.
