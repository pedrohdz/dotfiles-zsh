# Review notes for dotfiles-zsh

Personal zsh, tmux and home-manager dotfiles, deployed with homesick; see
`README.md`.  These choices are deliberate:

- **Shell style** follows `docs/convention-shell-style.md`.  Some older
  scripts do not comply yet; do not ask for unrelated rewrites in a change
  that doesn't touch them.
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
