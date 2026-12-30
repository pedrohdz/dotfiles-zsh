# Review notes for dotfiles-zsh

Personal zsh, tmux and home-manager dotfiles; see `README.md`.  These choices
are deliberate:

- **Conventions.**  Some older scripts do not comply yet; do not ask for
  unrelated rewrites in a change that doesn't touch them.
  - Shell scripts: `docs/convention-shell-style.md`
  - BATS tests: `docs/convention-bats.md`
  - Makefiles: `docs/convention-makefile.md`
- **The Makefile skips some scripts on purpose.**  `SHELLCHECK_SKIP` lists
  older scripts that fail `shellcheck`; `docs/follow-ups.md` tracks them.
  `SHELL_SCRIPTS` is a lazy `=` so `make help` does not run `git grep`.
  `test-bats` includes `integration-tmux`, which needs a tmux server: CI has
  one, agent sessions must not start it.
- **The workflow has no secrets and no write permissions, on purpose.**  The
  repo is public, so fork pull requests run it.  Do not suggest
  `pull_request_target`.  Actions are pinned by SHA (Dependabot bumps them),
  and the job name `pre-commit` is what branch protection matches.
- **Bash and zsh are both used.**  Executable scripts in `home/.local/bin`
  are bash unless the shebang says otherwise.  Files under
  `home/.local/etc/zsh/config.d` are sourced by zsh: they have no shebang and
  no strict mode, on purpose.
- **The scripts assume GNU tools** (`tac`, GNU `grep` and `awk`,
  `mktemp --directory`).  home-manager installs them, and `shell.nix` provides
  them to the tests on every platform.  Don't ask for BSD-compatible
  alternatives.
- **`tmux-url-picker` treats pane text as untrusted.**  `display-message` is
  always called with `-l` so a URL containing `#(command)` is never expanded.
  Keep that.
- **`allow-passthrough on`** in `home/.config/tmux/tmux.conf` is deliberate
  (Claude Code and other modern TUIs need it).
- **nixpkgs is pinned through the home-manager `flake.lock`**, which
  `shell.nix` reads, so the tests and the deployed machines use the same
  packages.  Do not suggest pinning it separately in `shell.nix`.
