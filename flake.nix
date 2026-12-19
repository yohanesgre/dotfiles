{
  description = "yohanes dotfiles - home-manager standalone (CachyOS x86_64-linux)";

  inputs = {
    nixpkgs.url = "github:NixOS/nixpkgs/nixos-unstable";
    home-manager = {
      url = "github:nix-community/home-manager";
      inputs.nixpkgs.follows = "nixpkgs";
    };
  };

  outputs =
    {
      self,
      nixpkgs,
      home-manager,
      ...
    }:
    let
      system = "x86_64-linux";
      pkgs = nixpkgs.legacyPackages.${system};
      mkHome =
        hostFile:
        home-manager.lib.homeManagerConfiguration {
          inherit pkgs;
          modules = [
            ./home/common.nix
            hostFile
          ];
        };
    in
    {
      # CachyOS host: the CachyOS profile on the shared base.
      homeConfigurations."yohanes@cachyos" = mkHome ./home/hosts/cachyos.nix;
      # Omarchy (Arch + Hyprland): shared base without the CachyOS profile
      homeConfigurations."yohanes@omarchy" = mkHome ./home/hosts/omarchy.nix;

      # Modules another flake can import. common.nix is the platform-neutral
      # base; cachyos.nix is the CachyOS layer a host adds on top of it.
      homeManagerModules = {
        common = ./home/common.nix;
        cachyos = ./home/profiles/cachyos.nix;
      };

      # Build a home configuration from another flake with its own pkgs (so
      # nixpkgs and home-manager follow that flake's inputs):
      #   dotfiles.lib.mkHome { inherit pkgs; modules = [ ./hosts/homeserver.nix ]; }
      # common.nix is always the first module; host modules come after it.
      lib.mkHome =
        {
          pkgs,
          modules ? [ ],
        }:
        home-manager.lib.homeManagerConfiguration {
          inherit pkgs;
          modules = [ ./home/common.nix ] ++ modules;
        };

      checks.${system} = {
        local-first-tests =
          pkgs.runCommand "local-first-tests"
            {
              nativeBuildInputs = [ pkgs.python3 ];
            }
            ''
              mkdir -p $TMPDIR/home/modules/env
              cp ${./home/modules/env/local-first.py} $TMPDIR/home/modules/env/local-first.py
              cp ${./home/modules/env/local-first.test.py} $TMPDIR/home/modules/env/local-first.test.py
              cd $TMPDIR
              python3 home/modules/env/local-first.test.py
              touch $out
            '';

        dotfiles-env-tests =
          pkgs.runCommand "dotfiles-env-tests"
            {
              nativeBuildInputs = [ pkgs.python3 ];
            }
            ''
              mkdir -p $TMPDIR/home/modules/env
              cp ${./home/modules/env/dotfiles-env.py} $TMPDIR/home/modules/env/dotfiles-env.py
              cp ${./home/modules/env/dotfiles-env.test.py} $TMPDIR/home/modules/env/dotfiles-env.test.py
              cp ${./home/modules/env/local-first.py} $TMPDIR/home/modules/env/local-first.py
              cd $TMPDIR
              python3 home/modules/env/dotfiles-env.test.py
              touch $out
            '';
      };

      devShells.${system} = {
        default = pkgs.mkShell {
          packages = [
            pkgs.nodejs_22
            pkgs.go
          ];
        };
        node24 = pkgs.mkShell { packages = [ pkgs.nodejs_24 ]; };
      };

      formatter.${system} = pkgs.nixfmt;
    };
}
