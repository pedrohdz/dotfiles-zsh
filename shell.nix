# Test and lint tools for this repo: `nix-shell`, or in CI
# `nix-shell --run 'bats tests/bats'`.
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

    # The scripts rely on the GNU tools home-manager installs (tac, GNU grep
    # and awk, mktemp --directory), so the tests get them on every platform.
    bash
    coreutils
    diffutils
    findutils
    gawk
    git
    gnugrep
    gnused
    jq

    # tmux-url-picker and tmux-pane-labels
    fzf
    tmux

    # tests/python (unittest).  tm-exclusions needs PyYAML.
    (python3.withPackages (ps: [ ps.pyyaml ]))
  ];
}
