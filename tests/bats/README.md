# BATS tests

Tests for the shell scripts in `home/.local/bin`.  `bats` and its libraries
(`bats-support`, `bats-assert`, `bats-file`) come from `shell.nix`, so run
inside `nix-shell`.

## The two directories

- **`unit/`** starts no tmux server.  Scripts run against a fake `tmux` and
  `fzf` on `PATH`.  Run with `bats -r tests/bats/unit`.
- **`integration-tmux/`** starts a private tmux server per test.  Only `fzf` is
  faked.  Run with `bats -r tests/bats/integration-tmux`.

`-r` is needed: without it bats reads only files directly in the directory it
is given.

Both directories can hold a file for the same script (for example
`tmux-url-picker.bats`).  Put a test in `unit/` unless it depends on tmux's own
behaviour, such as `capture-pane -J` joining wrapped lines or what
`list-windows` reports.  A script that is all tmux logic (`tmux-pane-labels`)
has only an `integration-tmux/` file.

## With make

`make test-bats` runs both directories, and `make tests/bats/unit@test-bats`
runs one (the name is the directory and the task, `PATH@TASK`).  `make help`
lists the rest.

## For agents

**Do not run `integration-tmux/`.**  Agent sessions in this repo are denied
`tmux` commands, and starting a tmux server through `bats`, `make` or a script
is the same action by another route, so `make test-bats`, `make test` and
`make pre-commit-all` are off limits too.  Run `unit/` yourself
(`make tests/bats/unit@test-bats`), write
`integration-tmux/` tests, and ask the user to run them and paste the output.

## Writing tests

The rules are in [docs/convention-bats.md](../../docs/convention-bats.md).
Start a test file with `load ../test_helper`; the helper's comments describe
the fakes and the private-tmux functions.
