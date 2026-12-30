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

The rules are in [docs/convention-bats.md](../../docs/convention-bats.md).
Start a test file with `load ../test_helper`; the helper's comments describe
the fakes and the private-tmux functions.
