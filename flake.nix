# 總綱：bondi 之系統，皆出於此。改則提交，nixos-rebuild 乃行。
{
  description = "bondi - Speedify bonding gateway VM (noVNC + Tailscale + pi-hole)";
  inputs.nixpkgs.url = "github:NixOS/nixpkgs/nixos-unstable";
  outputs = { self, nixpkgs }: {
    nixosConfigurations.bondi = nixpkgs.lib.nixosSystem {
      system = "x86_64-linux";
      modules = [ ./hosts/bondi.nix ];
    };
  };
}
