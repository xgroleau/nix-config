{
  config,
  lib,
  pkgs,
  ...
}:

let
  cfg = config.modules.backups;
  mail = config.modules.msmtp;
  stateDirs = [
    "/root/.ssh"
    "/root/.config/borg"
  ];
in
{
  options.modules.backups.borg = lib.mkOption {
    description = "Borg repositories backed up from temporary ZFS snapshots.";
    default = { };
    type = lib.types.attrsOf (
      lib.types.submodule {
        options = {
          repo = lib.mkOption { type = lib.types.str; };
          encryption = lib.mkOption { type = lib.types.attrsOf lib.types.str; };
          startAt = lib.mkOption { type = lib.types.str; };
        };
      }
    );
  };

  config = lib.mkIf (cfg.enable && cfg.borg != { }) {
    services.borgbackup.jobs = lib.mapAttrs (name: destination: {
      inherit (destination) repo encryption startAt;
      inherit (cfg) paths;
      environment.BORG_RSH = "ssh -i /etc/ssh/ssh_host_ed25519_key";
      compression = "auto,lzma";
      failOnWarnings = false;
      preHook = config.lib.backups.mountSnapshot;
      postHook = lib.optionalString mail.enable ''
        if [ "$exitStatus" -ne 0 ]; then
          printf 'From: %s\nTo: %s\nSubject: Borg %s\n\nBackup failed with exit code %s\n' \
            ${
              lib.escapeShellArgs [
                mail.from
                mail.to
                name
              ]
            } "$exitStatus" |
            ${pkgs.msmtp}/bin/msmtp -a default ${lib.escapeShellArg mail.to}
        fi
      '';
    }) cfg.borg;

    systemd.services = lib.mapAttrs' (
      name: _:
      lib.nameValuePair "borgbackup-job-${name}" {
        serviceConfig = {
          PrivateMounts = true;
          RuntimeDirectory = "borgbackup-job-${name}";
          RuntimeDirectoryMode = "0700";
        };
        postStop = config.lib.backups.releaseSnapshot;
        unitConfig.RequiresMountsFor =
          lib.unique (cfg.fileSystems ++ cfg.paths)
          ++ lib.optionals config.modules.preservation.enable stateDirs;
      }
    ) cfg.borg;

    preservation.preserveAt."/persist" = lib.mkIf config.modules.preservation.enable {
      directories = map (directory: {
        inherit directory;
        mode = "0700";
      }) stateDirs;
    };
  };
}
