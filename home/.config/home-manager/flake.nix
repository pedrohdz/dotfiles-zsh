{
  description = "Home Manager configuration";

  inputs = {
    nixpkgs.url = "github:NixOS/nixpkgs/nixos-26.11";
    # Pinned only for packages broken in 26.11; see modules/pinned-2605.nix.
    nixpkgs-2605.url = "github:NixOS/nixpkgs/nixos-26.05";
    home-manager = {
      url = "github:nix-community/home-manager/release-26.11";
      inputs.nixpkgs.follows = "nixpkgs";
    };
  };

  outputs = { nixpkgs, nixpkgs-2605, home-manager, ... }:
    let
      lib = nixpkgs.lib;

      mkPkgs = system: import nixpkgs {
        inherit system;
        config.allowUnfree = true;
      };

      mkPkgs2605 = system: import nixpkgs-2605 {
        inherit system;
        config.allowUnfree = true;
      };

      mkHm = system: username: homeDirectory:
        home-manager.lib.homeManagerConfiguration {
          pkgs = mkPkgs system;
          modules = [ ./home.nix ./modules/pinned-2605.nix ];
          extraSpecialArgs = {
            inherit username homeDirectory;
            pkgs2605 = mkPkgs2605 system;
          };
        };

      # IMPORTANT: hostnames must match what `hostname` prints on that machine
      hosts = {
        # TODO - Fix hostnam
        vortex-2 = {
          system = "aarch64-darwin";
          users = {
            pedro = "/Users/pedro";
            pfh = "/Users/pfh";
          };
        };

        vortex-3 = {
          system = "aarch64-darwin";
          users = {
            pedro = "/Users/pedro";
            pfh = "/Users/pfh";
          };
        };

        lima-dev-vm = {
          system = "aarch64-linux";
          users = {
            pedro = "/home/pedro";
            tester = "/home/tester";
          };
        };

        lima-dev-vm-new = {
          system = "aarch64-linux";
          users = {
            pedro = "/home/pedro";
            tester = "/home/tester";
          };
        };

        lima-dev-vm-old = {
          system = "aarch64-linux";
          users = {
            pedro = "/home/pedro";
            tester = "/home/tester";
          };
        };

        lima-dev-test = {
          system = "aarch64-linux";
          users = {
            pedro = "/home/pedro";
            tester = "/home/tester";
          };
        };

        ubuntu2404 = {
          system = "aarch64-linux";
          users = {
            tester = "/home/tester";
          };
        };

        ubuntu2604 = {
          system = "aarch64-linux";
          users = {
            tester = "/home/tester";
          };
        };

        github-action-runner = {
          system = "x86_64-linux";
          users = {
            tester = "/home/tester";
          };
        };
      };

      mkHostConfigs = host: cfg:
        lib.mapAttrs'
          (username: homeDirectory: {
            name = "${username}@${host}";
            value = mkHm cfg.system username homeDirectory;
          })
          cfg.users;

    in {
      homeConfigurations =
        lib.foldl' lib.recursiveUpdate { }
          (lib.mapAttrsToList mkHostConfigs hosts);
    };
}
