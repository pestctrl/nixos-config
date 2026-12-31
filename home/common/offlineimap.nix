{ config, lib, pkgs, ... }:

{
  home.packages = [ pkgs.offlineimap ];

  systemd.user.startServices = "sd-switch";

  systemd.user.services.offlineimap = {
    Unit = {
      Description = "OfflineIMAP - mail synchronization";
      After = [ "network-online.target" ];
      Wants = [ "network-online.target" ];
      X-RestartIfChanged = false;
    };

    Service = {
      Type = "oneshot";
      ExecStart = "${pkgs.offlineimap}/bin/offlineimap"; #  -u quiet
      # Restart on failure with a delay
      Restart = "on-failure";
      RestartSec = 30;
      # Timeout for long syncs
      TimeoutStartSec = 300;
      # Environment (optional, e.g. for GPG/pass-based passwords)
      Environment = [
        "PATH=${lib.makeBinPath [ pkgs.gnupg pkgs.pass pkgs.notmuch ]}"
        # afew only finds the config through this (or ~/.notmuch-config)
        "NOTMUCH_CONFIG=${config.xdg.configHome}/notmuch/default/config"
      ];
      # Index first so the pre-new hook (afew --move-mails) turns tag
      # changes into folder moves that offlineimap then pushes upstream.
      ExecStartPre = "${pkgs.notmuch}/bin/notmuch new";
      ExecStartPost = "${pkgs.notmuch}/bin/notmuch new";
    };

    Install = {
      WantedBy = lib.mkForce [ ];
    };
  };

  # Timer to run periodically
  systemd.user.timers.offlineimap = {
    Unit = {
      Description = "Run OfflineIMAP periodically";
    };

    Timer = {
      OnBootSec = "2min";
      OnUnitActiveSec = "5min";
      Unit = "offlineimap.service";
    };

    Install = {
      WantedBy = [ "timers.target" ];
    };
  };
}
