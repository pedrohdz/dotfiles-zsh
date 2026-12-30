# Convention: BATS tests

How the BATS tests under `tests/bats` are written.  The shell rules in
[convention-shell-style.md](convention-shell-style.md) apply to test code too,
except where this file says otherwise.  Layout and how to run the tests are in
`tests/bats/README.md`.

## Rules

1. One test file per script, named after it (`tmux-url-picker.bats`), in the
   directory that matches how it runs: `unit/` for tests that start no tmux
   server, `integration-tmux/` for tests that start a private one.  A script
   can have a file in both.
2. Start every file with `#!/usr/bin/env bats`, a header comment (what is
   covered, what is faked, what is left to the other directory), and
   `load ../test_helper`.
3. Name each test as a sentence that says what happens, and the consequence
   where it isn't obvious: `'a pane that cannot be read is an error'`.  A
   `topic:` prefix is fine for a group (`'extract: ...'`).  Single quotes.
4. Everything a test writes goes under `$BATS_TEST_TMPDIR`.  Never touch the
   real `$HOME`, git config, or a running tmux server.
5. Drive a script only through its command line, its environment and its
   stdin, and check its output, exit status and side effects.  Never grep or
   copy its source.  The exception is a library meant to be sourced, which a
   test may `source`.
6. Fake only what needs a server, hardware or secrets (`tmux`, `fzf`, `ssh`,
   `sops`).  Don't mock a tool the test can run for real: a mock mostly tests
   itself.
7. A fake logs its calls, answers from `FAKE_*` environment variables, and
   goes first on `PATH`.  Fakes used by more than one file live in
   `test_helper.bash`.
8. A guard that is invisible from outside (an escape, a flag, a check that
   refuses) gets a test that fails when the guard is removed.  Check that it
   does, on a scratch copy of the script.
9. Wait for tmux by polling with a timeout (`wait_for_pane`), never with a
   fixed `sleep`.


## Details

### File layout

```bash
#!/usr/bin/env bats
#
# home/.local/bin/tool: what it does, what is faked here, and where the rest
# is covered.

load ../test_helper

setup() {
  ...
}


#------------------------------------------------------------------------------
# Helper functions
#------------------------------------------------------------------------------
...


#------------------------------------------------------------------------------
# Section named for the behaviour
#------------------------------------------------------------------------------
@test '...' {
  ...
}
```

Section banners are the same as in shell scripts.  A file with one kind of test
can use a single `Tests` section.  Put the `setup` and `teardown` hooks first,
then helpers, then tests.  Helper functions get a one-line comment giving their
signature: `# extract <text>: runs the picker with <text> on stdin.`

### Style

- `set -o errexit` and friends are left out: bats runs each test with `set -e`.
- Locals are `_`-prefixed; helpers are `snake_case`; fixtures and paths set in
  `setup` are `UPPER_SNAKE` globals (`PICKER`, `STATE`).
- Lines stay under 80 columns.  A long `@test` name is the one exception, since
  it can't be wrapped.
- `shellcheck` can't parse `.bats` syntax.  `test_helper.bash` starts with
  `# shellcheck shell=bash` and is linted; the `.bats` files are not.

### Running the script

- `run cmd args` captures `$status` and `$output` (stdout and stderr merged).
  Follow it with `assert_success` or `assert_failure`, and give the status when
  it matters: `assert_failure 1`.
- Use `run --separate-stderr` when the stream matters, such as errors going to
  stderr.  `$output` is then stdout and `$stderr` is stderr.  It needs
  `bats_require_minimum_version 1.5.0`, which the helper already calls.
- Use `run !` for a command that must fail.  A bare `!` doesn't fail the test.
- If a command only has to succeed, call it directly: bats sets `set -e`.
- `run` executes in a subshell, so variables it sets are gone afterwards.
  Environment for one call goes in front: `TMUX_URL_LINES=50 run "$PICKER" %1`.
- stdin goes in with a here-string: `run "$PICKER" --extract <<< "$text"`.

### Assertions

Use `bats-assert` and `bats-file`, loaded by the helper with
`bats_load_library`.

- `assert_output 'exact text'` for data a script prints; `--partial` for
  messages, so a rewording of the surrounding text doesn't break the test.
- `assert_equal "$(cat file)" 'expected'` for files, and
  `assert_file_not_exists` for "nothing was written".
- Repeated checks become a helper with a clear failure message, like
  `assert_tmux_called` (see the helper), which prints the log it searched.

### Fakes

- Create them with `make_stubs`, `stub_tmux` and `stub_fzf`.  The fake
  records to `$STATE` and the test reads the record back.
- Make a fake fail on request through a variable (`FAKE_CAPTURE_FAILS=1`,
  `FAKE_FZF_STATUS=130`), not by writing a second fake.
- To test "a tool is missing", build a `PATH` without it (`path_without_fzf`)
  instead of deleting anything.

### Private tmux servers

For `integration-tmux/` tests:

- `start_tmux` in `setup`, `stop_tmux` in `teardown`.  `start_tmux` unsets
  `TMUX`, points `TMUX_TMPDIR` at a short `mktemp` directory (socket paths are
  limited to about 100 characters) and refuses to continue if `TMUX` is still
  set.  `stop_tmux` kills every server in that directory, including ones
  started with `-L`.
- `new_session` starts the session with `-f /dev/null`, so the user's
  `tmux.conf` is never read, at a fixed 200x50.
- Give panes short-lived commands (`sleep 30`), so a server that outlives a
  killed test run exits on its own.
- A target that means "a new window" needs the trailing colon:
  `new-window -t t:`.  Without it tmux reads `t` as window `t`.

### Tests that guard something

When a test exists to keep a guard in place (`display-message -l` stops a
`#(command)` in a URL from running), prove it can fail: copy the script and
tests to a scratch directory, remove the guard, and check the test goes red.
Don't commit the broken copy.

### Isolation from the environment

- Unset or override anything a script reads from the user's environment:
  `unset LABELS_MIN_SUM LABELS_SOCKET` in `setup`, and for git
  `GIT_CONFIG_GLOBAL=/dev/null GIT_CONFIG_SYSTEM=/dev/null`.
- Tests must pass inside `nix-shell` on any machine, relying only on the tools
  `shell.nix` provides.
