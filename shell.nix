# Test and lint tools for this repo: `nix-shell`, then `make help`.  In CI,
# `nix-shell --run 'make -j pre-commit-all'`.
#
# nixpkgs is not pinned here.  It is read from the home-manager flake's
# flake.lock, so the tests run against the same nixpkgs as the machines the
# dotfiles are deployed to, and `nix flake update` in
# home/.config/home-manager moves both at once.
let
  lock = builtins.fromJSON
    (builtins.readFile ./home/.config/home-manager/flake.lock);
  locked = lock.nodes.nixpkgs.locked;

  nixpkgs = fetchTarball {
    url = "https://github.com/${locked.owner}/${locked.repo}/archive/${locked.rev}.tar.gz";
    sha256 = locked.narHash;
  };

  pkgs = import nixpkgs { config = { }; overlays = [ ]; };
in

pkgs.mkShellNoCC {
  packages = with pkgs; [
    # Shell tests: tests/bats, tests/zsh
    (bats.withLibraries (p: [
      p.bats-assert
      p.bats-file
      p.bats-support
    ]))
    shellcheck
    zsh

    # Secret scanning: make lint-gitleaks
    gitleaks

    # GitHub Actions: make lint-actionlint, make lint-zizmor
    actionlint
    zizmor

    # nix-instantiate, for make lint-nix.
    nix

    # The scripts rely on the GNU tools home-manager installs (tac, GNU grep
    # and awk, mktemp --directory), so the tests get them on every platform.
    bash
    coreutils
    diffutils
    findutils
    gawk
    git
    gnumake
    gnugrep
    gnused
    jq

    # tmux-url-picker and tmux-pane-labels
    fzf
    tmux

    # The real ssh-agent and ssh-add, for the .profile agent tests.
    openssh

    # tests/python (unittest).  tm-exclusions needs PyYAML.
    (python3.withPackages (ps: [ ps.pyyaml ]))
  ];

  # Exports DOTFILES_ZSH_SHELL, which the Makefile checks, and registers the
  # git pre-commit hook.  The script is found from this file, so it does not
  # matter where nix-shell was started.
  shellHook = ''
    source '${toString ./.}/scripts/shell-env.sh' || exit 1
  '';
}
