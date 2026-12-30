# dotfiles-zsh

This project is a combination of my old dotfiles:

- [pedrohdz/dotfiles-tmux](https://github.com/pedrohdz/dotfiles-tmux)
- [pedrohdz/dotfiles-powerline](https://github.com/pedrohdz/dotfiles-powerline)
- [pedrohdz/dr-home](https://github.com/pedrohdz/dr-home)
- [pedrohdz/dotfiles-bash](https://github.com/pedrohdz/dotfiles-bash)


## Follow-ups

Planned work and ideas are tracked in [docs/follow-ups.md](docs/follow-ups.md).


## Make

`make help` lists the targets.  Run them inside `nix-shell`, which provides
the tools and refuses `make` anywhere else (the Makefile checks the shell it
was entered from).

- `make -j pre-commit-fast`: every lint, starting with `gitleaks` over the
  staged changes and the history.  `nix-shell` registers it as the git
  `pre-commit` hook.
- `make -j pre-commit-slow`: every test.
- `make -j pre-commit-all`: fast, then slow.
- `make tests/bats/unit@test-bats`: one BATS suite.  `test-bats` also runs
  `integration-tmux`, which starts a tmux server.

CI (`.github/workflows/ci.yaml`) runs `make -j pre-commit-all` in the
nix-shell on every pull request and push to `main`.  The job is named
`pre-commit`; branch protection matches on that name.

Commits need the shell too.  The hook runs `make`, so a commit from a plain
terminal, an editor or another worktree fails with "Not in the nix-shell"
until you run `nix-shell` in the checkout you commit from.  The hook is in
the repository's shared git config and works for every worktree, but each
checkout has its own `.nix-shell-id`, so the shell must be the one entered
there.  The hook needs git 2.54 or later; `nix-shell` warns when it cannot
install it.


## Conventions

- Shell scripts: [docs/convention-shell-style.md](docs/convention-shell-style.md).
- BATS tests: [docs/convention-bats.md](docs/convention-bats.md).
- Makefiles: [docs/convention-makefile.md](docs/convention-makefile.md).


## Upgrade/update cheetsheet

```shell
antigen snapshot ~/.homesick/repos/dotfiles-zsh/antigen-shapshot
antigen update
```


## Setup

```shell
git clone https://github.com/tmux-plugins/tpm "$XDG_CONFIG_HOME/tmux/plugins/tpm"
```

From within `tmux`:
- `prefix` + `I` (capital `i`, as in Install) to install `tmp` plugins.
- `prefix` + `alt` + `u` (lowercase `u` as in uninstall) to remove `tmp`
  plugins.
- `prefix` + `U` to update plugins


## Appendix

### References

- [Terminal color cheatsheet](https://jonasjacek.github.io/colors/)
