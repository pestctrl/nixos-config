{
  inputs = {
    nixpkgs.url = "github:nixos/nixpkgs/nixos-25.11";
    update.url = "github:nixos/nixpkgs/nixos-25.11";
    unstable.url = "github:nixos/nixpkgs/nixos-unstable";
    flake-utils.url = "github:numtide/flake-utils";

    nixos-hardware.url = "github:NixOS/nixos-hardware/master";

    home-manager = {
      url = "github:nix-community/home-manager/release-25.11";
      inputs.nixpkgs.follows = "nixpkgs";
    };
    emacs-overlay = {
      url = "github:nix-community/emacs-overlay/master";
      inputs.nixpkgs.follows = "nixpkgs";
    };
    nixos-wsl = {
      url = "github:nix-community/NixOS-WSL/main";
      inputs.nixpkgs.follows = "nixpkgs";
    };

    # drift = {
    #   url = "github:phlx0/drift";
    #   inputs = {
    #     nixpkgs.follows = "nixpkgs";
    #     flake-utils.follows = "flake-utils";
    #   };
    # };

    steam-frame-nix = {
      url = "github:lhns/steam-frame-nix";
      inputs.nixpkgs.follows = "nixpkgs";
    };
  };

  outputs = { self, nixpkgs, update, unstable, home-manager, nixos-hardware, emacs-overlay, flake-utils, ... }@inputs:
    (flake-utils.lib.eachDefaultSystem (system:
      let
        pkgs = import nixpkgs {
          inherit system;
          overlays =
            [emacs-overlay.overlays.default] ++
            (import ./common/overlays.nix inputs system);
        };
      in {
        packages = {
          mps-debug = pkgs.mps-debug;
        };

        devShells = rec {
          emacs-min = pkgs.mkShell {
            packages = with pkgs; [
              emacs
              git
              libtool
              cmake gcc gnumake
              roboto-mono ripgrep
            ];
          };

          emacs-devel = pkgs.mkShell {
            # packages = with pkgs; [mps-debug];
            # nativeBuildInputs = with pkgs; [ mps-debug ] ++ pkgs.emacs.nativeBuildInputs;
            # buildInputs = pkgs.emacs.buildInputs;
            # packages = with pkgs; [ mps-debug ];
            inputsFrom = with pkgs; [ emacs ];
            packages = with pkgs; [ mps ];
            buildInputs = with pkgs; [ xorg.libXrandr ];

            shellHook = ''
            echo "MPS debug environment!"
            set -x
            export MPS_LIB="${pkgs.mps-debug}/lib"
            export MPS_INC="${pkgs.mps-debug}/include"
            unset EMACSLOADPATH
            set +x
            echo "Configure Command: "
            echo -n '  LDFLAGS="-L$MPS_LIB" CFLAGS="-O0 -g3 -isystem $MPS_INC" '
            echo './configure --with-mps=debug --with-native-compilation=no --enable-checking="yes,glyphs"'
          '';
          };

          default = emacs-devel;

          pymupdf = pkgs.mkShell {
            venvDir = "./venv";
            buildInputs = with pkgs.python312Packages; [
              venvShellHook
              python
              pymupdf
              icecream
            ];
          };
        };
      })) //
    (
      let
        system = "x86_64-linux";
        pkgs = import nixpkgs {
          system = "x86_64-linux";
          overlays =
            [emacs-overlay.overlays.default] ++
            (import ./common/overlays.nix inputs "x86_64-linux");
        };
        importPkgs = system:
          (import nixpkgs {
            inherit system;
            config.allowUnfree = true;
            overlays =
              [emacs-overlay.overlays.default] ++
              (import ./common/overlays.nix inputs system);
          });
        mkSystem = h: {
          "${h}" = nixpkgs.lib.nixosSystem {
            system = "x86_64-linux";
            specialArgs = { inherit inputs; };
            modules = [
              (./. + "/hosts/${h}/configuration.nix")
              { nixpkgs.config.allowUnfree = true; }
              home-manager.nixosModules.home-manager
              {
                home-manager.extraSpecialArgs = { inherit inputs; };
                home-manager.useGlobalPkgs = true;
                home-manager.useUserPackages = true;
                home-manager.users.benson = ./home/users/benson.nix;
              }
            ];
          };
        };
      in
        {
          nixosConfigurations =
            (pkgs.lib.foldr (a: b: a // b) {}
              (map mkSystem ["NixDawn" "NixFrame" "Ythotha"]))

            // {
	            NixWSL = nixpkgs.lib.nixosSystem {
                inherit system;
                specialArgs = { inherit inputs; };
                modules = [
                  ./common/configuration.nix
                  ./hosts/NixWSL/configuration.nix
                  { nixpkgs.config.allowUnfree = true; }
                ];
              };

              NixGate = nixpkgs.lib.nixosSystem {
                inherit system;
                specialArgs = { inherit inputs; };
                modules = [
                  ./common/configuration.nix
                  ./hosts/NixGate/configuration.nix
                ];
              };

              NixSentinel = nixpkgs.lib.nixosSystem {
                inherit system;
                specialArgs = { inherit inputs; };
                modules = [
                  ./common/configuration.nix
                  ./hosts/NixSentinel/configuration.nix
                ];
              };

              # LenoNix = nixpkgs.lib.nixosSystem {
              #   system = "x86_64-linux";
              #   modules = [ ./hosts/NixFrame/configuration.nix ];
              # };
            };

          homeConfigurations = {
            "benson" = home-manager.lib.homeManagerConfiguration {
              pkgs = importPkgs "x86_64-linux";
              extraSpecialArgs = { inherit inputs; };
              modules = [
                ./home/users/benson.nix
              ];
            };

            "a0487752" = home-manager.lib.homeManagerConfiguration {
              pkgs = importPkgs "x86_64-linux";
              extraSpecialArgs = { inherit inputs; };
              modules = [
                ./home/users/work.nix
              ];
            };

            # For the steam frame
            "steamos" = home-manager.lib.homeManagerConfiguration {
              pkgs = importPkgs "aarch64-linux";
              extraSpecialArgs = {
                inherit inputs;
                username = "steamos";
                homeDirectory = "/home/steamos";
              };
              modules = [
                inputs.steam-frame-nix.homeManagerModules.default
                ./home/users/steam-frame.nix
              ];
            };
          };
        }
    );
}
