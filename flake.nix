# 總綱：bondi 之系統，皆出於此。改則提交，nixos-rebuild 乃行。
# 映像直出：nix build .#qcow2 — 無需安裝器。
{
  description = "bondi - Speedify bonding gateway VM (noVNC + Tailscale + pi-hole)";
  inputs.nixpkgs.url = "github:NixOS/nixpkgs/nixos-unstable";
  outputs = { self, nixpkgs }:
    let
      bondi = nixpkgs.lib.nixosSystem {
        system = "x86_64-linux";
        modules = [ ./hosts/bondi.nix ]
          ++ nixpkgs.lib.optional (builtins.pathExists ./hosts/secret.nix) ./hosts/secret.nix;
      };
      pkgs = nixpkgs.legacyPackages.x86_64-linux;
    in {
      nixosConfigurations.bondi = bondi;
      packages.x86_64-linux.qcow2 = import "${nixpkgs}/nixos/lib/make-disk-image.nix" {
        inherit pkgs;
        lib = nixpkgs.lib;
        config = bondi.config;
        format = "qcow2";
        diskSize = "10240M";
        partitionTableType = "legacy";
        installBootLoader = true;
        memSize = 2048;
      };
    };
}
