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


## Worktrees and the prompt

Repos are bare clones with `@branch` worktrees.  The git config sets
`worktree.useRelativePaths`, so the worktree links stay relative and work
from any mount point.  That enables `extensions.relativeWorktrees`: a git
that does not know it (Ubuntu's `/usr/bin/git` 2.43, for one) refuses the
repo.  Convert an existing repo with `git worktree repair --relative-paths`,
run from the project directory.

`gitstatusd`, which feeds the p10k `vcs` segment, bundles an old libgit2
that cannot open those repos.  The `git_fallback` segment in
`home/.p10k.zsh` fills in: the branch comes from `HEAD`, the change counters
from one `git status` capped at 200 ms.

In a repo with many untracked or ignored files (`node_modules`, build
output) on a slow mount such as virtiofs, that `git status` can exceed the
limit.  The prompt then shows the branch, a red x and the limit, without the
counters.  Fix it per repo, from inside a worktree:

```shell
git update-index --test-untracked-cache  # does the mount keep mtimes?
git config core.untrackedCache true      # or: feature.manyFiles true
git status                               # builds the cache, once
```

- The cache lives in each worktree's own index, so run `git status` once in
  every worktree.
- The prompt never writes the cache (`--no-optional-locks`); a plain git
  command of yours refreshes it.
- Do not use `core.fsmonitor` on such a mount: it misses changes made on the
  other side.
- Blunt alternative: `P10K_GIT_FALLBACK_UNTRACKED_FILES=no` skips untracked
  files in every repo, at the cost of the `?N` counter.  The other knobs are
  `P10K_GIT_FALLBACK_TIMEOUT` and `P10K_GIT_FALLBACK_SHOW_ERRORS`.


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
