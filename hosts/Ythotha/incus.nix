{ config, pkgs, ... }:

{
  virtualisation.incus = {
    ui.enable = true;
    enable = true;
    preseed.config."core.https_address" = ":8443";
  };
  networking.nftables.enable = true;
  networking.firewall.trustedInterfaces = [ "incusbr0" ];
  networking.firewall.allowedTCPPorts = [ 8443 ];

  users.users.benson.extraGroups = ["incus-admin"];
}
