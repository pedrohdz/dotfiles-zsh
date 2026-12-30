# dotfiles-zsh

This project is a combination of my old dotfiles:

- [pedrohdz/dotfiles-tmux](https://github.com/pedrohdz/dotfiles-tmux)
- [pedrohdz/dotfiles-powerline](https://github.com/pedrohdz/dotfiles-powerline)
- [pedrohdz/dr-home](https://github.com/pedrohdz/dr-home)
- [pedrohdz/dotfiles-bash](https://github.com/pedrohdz/dotfiles-bash)


## Follow-ups

Planned work and ideas are tracked in [docs/follow-ups.md](docs/follow-ups.md).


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
