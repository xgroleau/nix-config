{
  config,
  lib,
  pkgs,
  ...
}:

let
  cfg = config.modules.preservation;
  serviceDirectories = lib.attrValues cfg.services.directories;
  directorySettings = dir: { inherit (dir) user group mode; };
  preservedDirectory =
    dir:
    directorySettings dir
    // {
      inherit (dir) directory;
    }
    // lib.optionalAttrs (dir.parentMode != null) {
      configureParent = true;
      parent.mode = dir.parentMode;
    };
  serviceChecks =
    name: dir:
    lib.genAttrs ([ name ] ++ dir.additionalUnits) (_: {
      unitConfig = {
        RequiresMountsFor = lib.mkBefore [ dir.directory ];
        AssertPathIsMountPoint = [ dir.directory ];
      };
    });
  logrotateState = "/state/var/lib/logrotate.status";
  shadow = "/persist/etc/shadow";
  copyShadow = pkgs.writeShellScript "copy-shadow" ''
    set -eu
    export PATH=${
      lib.makeBinPath [
        pkgs.coreutils
        pkgs.util-linux
      ]
    }

    mountpoint -q /persist
    test -s "$1"
    tmp=$(mktemp "$2.XXXXXX")
    trap 'rm -f "$tmp"' EXIT
    cat "$1" > "$tmp"
    mv -fT "$tmp" "$2"
  '';
  saveShadow = "${copyShadow} /etc/shadow ${shadow}";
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

    services.enable = lib.mkEnableOption "service persistence";

    services.directories = lib.mkOption {
      description = "State directories keyed by systemd service name.";
      default = { };
      type = lib.types.attrsOf (
        lib.types.submodule {
          options = {
            directory = lib.mkOption { type = lib.types.path; };
            user = lib.mkOption { type = lib.types.str; };
            group = lib.mkOption { type = lib.types.str; };
            mode = lib.mkOption { type = lib.types.str; };
            fallback = lib.mkOption {
              description = "Who creates the local directory when service persistence is disabled.";
              type = lib.types.enum [
                "tmpfiles"
                "service"
              ];
              default = "tmpfiles";
            };
            parentMode = lib.mkOption {
              description = "Optional permission mode for the parent of a preserved directory.";
              type = lib.types.nullOr lib.types.str;
              default = null;
            };
            additionalUnits = lib.mkOption {
              description = "Other systemd services that require this mount.";
              type = lib.types.listOf lib.types.str;
              default = [ ];
            };
          };
        }
      );
    };
  };

  config = lib.mkMerge [
    (lib.mkIf (cfg.enable || cfg.services.enable) {
      preservation.enable = true;
    })

    (lib.mkIf cfg.services.enable {
      preservation.preserveAt."/services".directories = map preservedDirectory serviceDirectories;
      systemd.services = lib.mkMerge (lib.mapAttrsToList serviceChecks cfg.services.directories);
    })

    (lib.mkIf (!cfg.services.enable) {
      systemd.tmpfiles.settings = lib.mkMerge (
        map (dir: {
          preservation."${dir.directory}".d = directorySettings dir;
        }) (lib.filter (dir: dir.fallback == "tmpfiles") serviceDirectories)
      );
    })

    (lib.mkIf cfg.enable {
      boot.initrd.systemd.enable = true;

      fileSystems."/persist".neededForBoot = true;
      fileSystems."/state".neededForBoot = true;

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
            {
              # Account activation reads UID and GID maps before stage 2 mounts.
              directory = "/var/lib/nixos";
              inInitrd = true;
            }
          ]
          ++ lib.optional (config.systemd.services.dhcpcd.enable or false) {
            directory = "/var/lib/dhcpcd";
            user = "dhcpcd";
            group = "dhcpcd";
          };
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

    (lib.mkIf (cfg.enable && config.users.mutableUsers) {
      # passwd replaces shadow by rename, so it needs a regular file in /etc.
      system.activationScripts = {
        restoreShadow = {
          deps = [ "specialfs" ];
          text = ''
            mountpoint -q /persist || exit 1
            mkdir -p /persist/etc || exit 1

            if [[ ! -e /etc/shadow && -e ${shadow} ]]; then
              ${copyShadow} ${shadow} /etc/shadow || exit 1
            fi
          '';
        };
        users.deps = [ "restoreShadow" ];
        saveShadow = lib.stringAfter [ "users" ] saveShadow;
      };

      systemd.services.preserve-shadow = {
        description = "Save local password changes at shutdown";
        wantedBy = [ "multi-user.target" ];
        unitConfig.RequiresMountsFor = [ "/persist" ];
        serviceConfig = {
          Type = "oneshot";
          RemainAfterExit = true;
          ExecStop = saveShadow;
        };
      };
    })

    (lib.mkIf (cfg.enable && config.services.logrotate.enable) {
      # Logrotate replaces its state file by rename, which fails on a file bind mount.
      services.logrotate.extraArgs = [
        "--state"
        logrotateState
      ];
      systemd.services.logrotate.unitConfig.RequiresMountsFor = [ logrotateState ];
    })
  ];
}
