# Follow-ups

Things to do next.  Tick an item when it lands, and move anything that grows
into a project of its own into its own file.

Last reviewed: 2026-12-30.


## Planned

Pedro's list, in no particular order.

- [ ] **`d` with fzf.**  `d` (the directory ring, see
  `home/.local/etc/zsh/config.d/800-dirring.zsh`) lists the ring and `d N`
  jumps to entry N.  Make a bare `d` open `fzf` over the ring, with a preview of
  the directory, and jump on Enter.  Keep `d N` and `d -N` working as they do
  today.  `tests/zsh/test-dirring.zsh` already covers the ring and is the place
  for tests.
- [ ] **Treat `@` as part of a word in tmux copy.**  Worktree directories are
  named `@something`.  `@` is in `word-separators` in
  `home/.config/tmux/tmux.conf`, so double-click and word motions in copy mode
  stop at it.  Remove it from that list and check double-click, `w`/`b`/`e` in
  copy mode, and selection in WezTerm.
- [ ] **Jump between prompts in tmux.**  Copy mode has `previous-prompt` and
  `next-prompt` (and `-o` to land on the start of a command's output).  They
  only work if the shell emits OSC 133 marks (`ESC ] 133 ; A` at the prompt,
  `ESC ] 133 ; C` where output starts).  The zsh config does not emit them yet,
  so this starts with adding them, with powerlevel10k in mind.  Then bind the
  two commands to something comfortable in `copy-mode-vi`.  The same marks give
  WezTerm its `ScrollToPrompt` and are the base for the next item, so do this
  first.
- [x] **Set up GitHub Actions.**  Done: `.github/workflows/ci.yaml` runs
  `make -j pre-commit-all` in the nix-shell, `lint-actionlint` and
  `lint-zizmor` check the workflows, and `.github/dependabot.yml` bumps the
  pinned action digests.  Left: no Nix cache yet (add one if runs are slow).
- [ ] **Build the home-manager configuration in CI.**  A separate job for the
  `github-action-runner` host already defined in
  `home/.config/home-manager/flake.nix`.  Decide first whether to build or
  only evaluate, and whether it needs a cache.
- [ ] **Copy from tmux with a tighter prompt.**  Two variants, bound to
  different keys:
  - *General* (Slack, tickets, email): copy a command and its output with the
    powerlevel10k prompt reduced to a plain `$ command` line.
  - *Claude Code*: the same block, plus what Claude needs to act on it: the
    absolute working directory (`#{pane_current_path}`), the exit status, the
    git branch, and the host.
  Both need to know where a command starts and ends, which is what the OSC 133
  marks from the prompt-jumping item provide.  The rewriting itself is best done
  in a small script in `home/.local/bin`, with BATS tests, fed from
  `capture-pane`.
- [ ] **A prettier tmux status line.**  Currently a purple bar (`colour53`) with
  the battery, CPU and RAM plugins.  Bring it in line with the jellybeans and
  Molokai colors used elsewhere, style the window list, and decide what is worth
  showing at a glance.  Related clean-up: those plugins query their options on
  every refresh and flood `tmux show-messages`, so the 100-message log is gone
  within seconds; raise `status-interval` or `message-limit`, or find a quieter
  way.


## URL picker (`prefix u`)

Ideas for streamlining `home/.local/bin/tmux-url-picker`.

- [ ] **One key to open the URL on the host** instead of copy and paste.  Done
  with a WezTerm user variable (`SetUserVar`) and a `user-var-changed` handler
  that calls `wezterm.open_with`.  Needs a per-session nonce, a confirmation
  prompt, and an allowlist of hosts, because anything that can print to the
  terminal could otherwise open pages on the host.  `allow-passthrough` is
  already `on` in the tmux config.  The Lima VM and the host terminal share only
  the terminal stream, so the nonce has to be readable on both sides.
- [ ] **Quieter, clearer feedback.**  With one URL it copies at once, and the
  "Copied" message disappears after one second (`display-time 1000`).  Make the
  confirmation easier to notice without slowing the common case.
- [ ] **A cleaner binding.**  The `run-shell -C` form in `tmux.conf` works
  around `display-popup` not expanding `#{pane_id}`, but the nested quotes are
  hard to read.  A launcher mode inside the script would hide them.
- [ ] **Smarter candidates.**  Drop fragments such as
  `https://example.com/$(printf` that come from a command line and not from
  output, and prefer URLs from the most recent command.
- [ ] **Pick other tokens too**, extrakto-style: paths, git hashes, IP
  addresses.


## Loose ends

- [x] BATS tests under `tests/bats/` for `tmux-url-picker` and
  `tmux-pane-labels`: see `tests/bats/README.md`.  Still to do: a
  `docs/convention-bats.md`, and tests for the hooks in `tmux.conf`.
- [x] Run the existing zsh and Python test suites inside `shell.nix`.  Both
  pass (`make test-zsh`, `make test-python`).  `tests/zsh/test-dirring.zsh`
  needed a fix first: it assumed `TMPDIR=/tmp`.
- [ ] Make `lint-shellcheck` cover the scripts listed in `SHELLCHECK_SKIP` in
  the `Makefile`.  Each fails `shellcheck` today; fix one and delete it from
  the list.
- [x] Re-run the pane-label test harness now that the hooks use slot `[100]`.
  Done 2026-12-30: all 18 `integration-tmux` tests pass under
  `make -j pre-commit-all`.
- [x] Align the two new tmux scripts with
  `docs/convention-shell-style.md`.  Done; the BATS tests in
  `tests/bats` stay green.
- [ ] Add `prefix u`, `:labels` and `prefix M-r` to
  `home/.local/share/pedrohdz/dotfiles-zsh/cheat-sheet.md`.
- [ ] Turn on GitHub secret scanning and push protection for this repository
  (Settings, Code security).  Both are off.
- [ ] `window-size manual` set in `tmux.conf` stopped the tmux 3.6a server from
  starting while testing.  Not understood; worth a minimal reproduction and a
  report upstream if it holds.
- [ ] Bumping the packaged `cf` CLI is manual: see the steps in
  `home/.config/home-manager/pkgs/cf/default.nix`.  Dependabot cannot do it,
  because `miniflare` pins exact dependency versions.
- [ ] Drop the nixpkgs 26.05 pin for `hopenpgp-tools`.  It is broken in 26.11
  (and `nixos-unstable`) because its Haskell dependency `rank2classes` is on
  nixpkgs' broken list ([`broken.yaml`][broken], Hydra failure 2026-12-23), so
  `home/.config/home-manager/modules/pinned-2605.nix` takes it from a second
  nixpkgs input.  When `rank2classes` leaves that list, move the package back
  into `home.nix`, delete the module, and remove the `nixpkgs-2605` input.
  The pin is a stopgap: 26.05 reaches end of life around the end of 2026.

[broken]: https://github.com/NixOS/nixpkgs/blob/nixos-26.11/pkgs/development/haskell-modules/configuration-hackage2nix/broken.yaml


## Ideas

- **Worktree and project switcher with fzf.**  List the `@name` worktrees under
  the dev directories and jump to one, in the same spirit as `d`.
- **Show the working directory and git branch in the pane border label**,
  next to the pane number and running command.
- **WezTerm quick-select patterns** for git hashes and `@worktree` paths.
