{
  config,
  lib,
  ...
}:

let
  cfg = config.modules.preservation;
  hostKeyLinks =
    { path, ... }:
    map
      (file: {
        inherit file;
        how = "symlink";
        inInitrd = true;
      })
      [
        path
        "${path}.pub"
      ];
in
{
  options.modules.preservation = {
    enable = lib.mkEnableOption "system persistence under /persist and /state";

    services.enable = lib.mkEnableOption "service persistence under /services";
  };

  config = lib.mkMerge [
    (lib.mkIf (cfg.enable || cfg.services.enable) {
      preservation.enable = true;
    })

    (lib.mkIf cfg.enable {
      boot.initrd.systemd.enable = true;

      fileSystems."/persist".neededForBoot = true;
      fileSystems."/state".neededForBoot = true;

      services.userborn = {
        enable = true;
        passwordFilesLocation = "/persist/etc";
      };

      systemd.suppressedSystemUnits = [ "systemd-machine-id-commit.service" ];

      services.journald.storage = "persistent";

      systemd.tmpfiles.settings."01-var-lib-private"."/var/lib/private".d = {
        user = "root";
        group = "root";
        mode = "0700";
      };

      preservation.preserveAt = {
        "/persist" = {
          files = [
            {
              file = "/etc/machine-id";
              inInitrd = true;
            }
          ]
          ++ lib.concatMap hostKeyLinks config.services.openssh.hostKeys;

          directories = [
            "/var/lib/nixos"
          ];
        };

        "/state" = {
          directories = [
            "/var/lib/systemd"
            "/var/log"
            "/var/spool"
          ];
        };
      };
    })
  ];
}
