{
  config,
  lib,
  ...
}:

let
  cfg = config.modules.preservation;
  ed25519Key = "/etc/ssh/ssh_host_ed25519_key";
  rsaKey = "/etc/ssh/ssh_host_rsa_key";
  hostKeyLink = file: {
    inherit file;
    how = "symlink";
    inInitrd = true;
  };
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

      # A live switch can precede the first boot that creates the links.
      services.openssh.hostKeys = [
        {
          type = "ed25519";
          path = "/persist${ed25519Key}";
        }
        {
          type = "rsa";
          bits = 4096;
          path = "/persist${rsaKey}";
        }
      ];

      age.identityPaths = [ "/persist${ed25519Key}" ];

      # Need state for boot
      fileSystems."/persist".neededForBoot = true;
      fileSystems."/state".neededForBoot = true;

      services.userborn = {
        enable = true;
        passwordFilesLocation = "/persist/etc";
      };

      systemd.suppressedSystemUnits = [ "systemd-machine-id-commit.service" ];

      # Keep journald persistent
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
            (hostKeyLink ed25519Key)
            (hostKeyLink "${ed25519Key}.pub")
            (hostKeyLink rsaKey)
            (hostKeyLink "${rsaKey}.pub")
          ];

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
