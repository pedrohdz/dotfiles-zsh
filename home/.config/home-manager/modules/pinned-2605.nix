# Packages pinned to nixpkgs 26.05 because they are broken in 26.11.
# Drop an entry (and the nixpkgs-2605 flake input once empty) when
# the package builds again on the main nixpkgs.
{ pkgs2605, ... }:

{
  home.packages = [
    # rank2classes is marked broken in 26.11 and nixos-unstable.
    # TODO: Drop this pin once rank2classes is removed from the list of
    # broken Haskell packages (search for "rank2classes"):
    #   https://github.com/NixOS/nixpkgs/blob/nixos-26.11/pkgs/development/haskell-modules/configuration-hackage2nix/broken.yaml
    # Last failure: https://hydra.nixos.org/build/356111543 (2026-12-23)
    pkgs2605.haskellPackages.hopenpgp-tools
  ];
}
