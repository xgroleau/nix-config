{
  config,
  lib,
  pkgs,
  ...
}:

let
  domain = "xgroleau.com";
  mkLocalHost = port: "localhost:${toString port}";
  duplicatiDir = "/var/lib/duplicati";

  # Duplicati tracks file history by the original absolute paths.
  backupSources = {
    "/data/backups" = "/backups";
    "/vault/authentik/media" = config.modules.authentik.mediaDir;
    "/vault/immich" = config.modules.immich.configDir;
    "/vault/mealie" = config.modules.mealie.dataDir;
    "/vault/opencloud" = config.modules.opencloud.configDir;
  };
  backupFolders = [ "/documents" ] ++ builtins.attrValues backupSources;
in
{
  imports = [
    ../base-config.nix
    ../server-config.nix
    ./disko.nix
    ./hardware-configuration.nix
  ];

  config = {
    # Custom modules
    modules = {
      preservation.services.enable = true;

      home = {
        enable = true;
        username = "xgroleau";
        profile = "minimal";
      };

      ssh.enable = true;
      secrets.enable = true;

      monitoring = {
        # Jyggalag monitors this server
        target = {
          enable = true;
          lokiAddress = "http://jyggalag:13100/loki/api/v1/push";
          prometheusPort = 13150;
          alloyPort = 13030;
          containerSystemd.enable = true;
        };
      };

      attic = {
        enable = true;
        port = 15000;
        dataDir = "/data/attic";
        environmentFile = config.age.secrets.atticEnv.path;
      };

      authentik = {
        enable = true;
        port = 9000;
        metricsPort = 9300;
        dataDir = "/var/lib/authentik";
        backupDir = "/backups/authentik";
        mediaDir = "/var/lib/authentik/media";
        envFile = config.age.secrets.authentikEnv.path;
        ldap = {
          enable = true;
          ldapPort = 9389;
          ldapsPort = 9636;
          metricsPort = 9301;
        };
      };

      caddy = {
        enable = true;
        openFirewall = true;
        dataDir = "/var/lib/caddy";
        email = "xavgroleau@gmail.com";
        reverseProxies = {
          "authentik.${domain}" = mkLocalHost config.modules.authentik.port;
          "immich.${domain}" = mkLocalHost config.modules.immich.port;
          "jellyfin.${domain}" = mkLocalHost (config.services.jellyfin.port or 8096);
          "jellyseerr.${domain}" = mkLocalHost (config.services.seerr.port or 5055);
          "mealie.${domain}" = mkLocalHost config.modules.mealie.port;
          "miniflux.${domain}" = mkLocalHost config.modules.miniflux.port;
          "ntfy.${domain}" = mkLocalHost config.modules.ntfy.port;
          "opencloud.${domain}" = mkLocalHost config.modules.opencloud.port;
          "collabora.opencloud.${domain}" = mkLocalHost config.modules.opencloud.collabora.collaboraPort;
          "paperless.${domain}" = mkLocalHost config.modules.paperlessNgx.port;
          "vaultwarden.${domain}" = mkLocalHost config.modules.vaultwarden.port;

          "overseerr.${domain}" = "unraid:5055"; # Temporary
          "foundry.${domain}" = "unraid:30000"; # Temporary
          "ddbi.${domain}" = "unraid:30001"; # Temporary
        };
      };

      immich = {
        enable = true;
        port = 10300;
        url = "https://immich.${domain}";
        configDir = "/var/lib/immich/config";
        dataDir = "/documents/immich";
        backupDir = "/backups/immich";
        databaseDir = "/var/lib/immich/database";
        envFile = config.age.secrets.immichEnv.path;
      };

      media-server = {
        enable = true;
        dataDir = "/data/media-server";
        backupDir = "/backups";
        downloadDir = "/media/deluge-downloads";
        mediaDir = "/media/media";
        gluetunEnvFile = config.age.secrets.gluetunEnv.path;
      };

      opencloud = {
        enable = true;
        port = 11200;
        configDir = "/var/lib/opencloud";
        dataDir = "/documents/opencloud";
        environmentFiles = [ config.age.secrets.opencloudEnv.path ];
        domain = "opencloud.${domain}";
        collabora = {
          enable = true;
          collaboraPort = 11210;
          collaboraDomain = "collabora.opencloud.xgroleau.com";
        };
      };

      mealie = {
        enable = true;
        port = 10400;
        url = "https://mealie.${domain}";
        credentialsFile = config.age.secrets.mealieEnv.path;
        dataDir = "/var/lib/mealie";
      };

      miniflux = {
        enable = true;
        port = 10500;
        url = "https://miniflux.${domain}";
        envFile = config.age.secrets.minifluxEnv.path;
        dataDir = "/var/lib/miniflux";
        backupDir = "/backups/miniflux";
      };

      msmtp = {
        enable = true;
        host = "mail.gmx.com";
        from = "sheogorath@gmx.com";
        to = "xavgroleau@gmail.com";
        username = "xavgroleau@gmx.com";
        passwordFile = config.age.secrets.gmxPass.path;
      };

      n8n = {
        enable = true;
        port = 5678;
        # dataDir = "/vault/n8n8"; Read only for now?
      };

      ntfy = {
        enable = true;
        url = "https://ntfy.${domain}";
        envFile = config.age.secrets.ntfyEnv.path;
        dataDir = "/var/lib/ntfy";
        port = 10600;
      };

      # minecraft = {
      #   enable = true;
      #   port = 25665;
      #   openFirewall = true;

      #   name = "Yofo";
      #   type = "FABRIC";
      #   version = "26.2";
      #   dataDir = "/data/minecraft/yofo";
      #   # packwizPackUrl = "https://raw.githubusercontent.com/xgroleau/yofo-modpack/refs/tags/v1.0.5/pack.toml";
      # };

      # abioticFactor = {
      #   enable = true;
      #   restart = true;
      #   port = 7777;
      #   queryPort = 27015;
      #   name = "Yofo";
      #   maxPlayers = 10;
      #   passwordFile = config.age.secrets.abioticFactorPass.path;
      #   openFirewall = true;
      #   dataDir = "/data/abiotic-factor";
      # };

      # arkSurvivalAscended = {
      #   enable = true;
      #   port = 7777;
      #   openFirewall = true;
      #   dataDir = "/data/arkSurvivalAscended";
      # };

      # palworld = {
      #   enable = true;
      #   restart = true;
      #   port = 8211;
      #   openFirewall = true;
      #   dataDir = "/data/palworld";
      # };

      paperlessNgx = {
        enable = true;
        port = 10700;
        url = "https://paperless.${domain}";
        backupDir = "/backups/paperless";
        mediaDir = "/documents/paperless";
        dataDir = "/var/lib/paperless";
        consumptionDir = "/documents/paperless/consumption";
        envFile = config.age.secrets.paperlessNgxEnv.path;
      };

      # valheim = {
      #   enable = true;
      #   restart = true;
      #   port = 2456;
      #   name = "Yofo";
      #   passwordFile = config.age.secrets.valheimPass.path;
      #   openFirewall = true;
      #   dataDir = "/data/valheim";
      # };

      vaultwarden = {
        enable = true;
        port = 10800;
        backupDir = "/backups/vaultwarden";
        domain = "vaultwarden.${domain}";
        envFile = config.age.secrets.vaultwardenEnv.path;
      };
    };

    preservation.preserveAt = lib.mkIf config.modules.preservation.services.enable {
      "/services".directories = [
        {
          directory = duplicatiDir;
          user = config.services.duplicati.user;
          group = "duplicati";
          mode = "0700";
        }
      ];
    };

    services = {

      borgbackup.jobs."unraid" = {
        paths = backupFolders ++ config.modules.media-server.backupPaths;
        exclude = [ ];
        repo = "ssh://borg@unraid:2222/backup/sheogorath";
        encryption = {
          mode = "none";
        };
        environment.BORG_RSH = "ssh -i /etc/ssh/ssh_host_ed25519_key";
        compression = "auto,lzma";
        startAt = "*-*-* 04:00:00";
        failOnWarnings = false;
        postHook = ''
          if [ $exitStatus -ne 0 ]; then
             echo -e "From: sheogorath@gmx.com\nTo: xavgroleau@gmail.com\nSubject: Borg unraid\n\nFailed to backup borg job unraid with exitcode $exitStatus\n" | ${pkgs.msmtp}/bin/msmtp -a default xavgroleau@gmail.com
          fi
        '';
      };

      cloudflare-dyndns = {
        enable = true;
        deleteMissing = false;
        domains = [ domain ];
        apiTokenFile = config.age.secrets.cloudflareXgroleau.path;
      };

      duplicati = {
        enable = true;
        port = 14000;
        interface = "0.0.0.0";
        user = "root";
      };
    };

    systemd.services = {
      duplicati = {
        unitConfig = {
          RequiresMountsFor = [
            duplicatiDir
            "/vault"
            "/data"
          ]
          ++ backupFolders;
          AssertPathIsMountPoint = lib.mkIf config.modules.preservation.services.enable duplicatiDir;
          AssertFileNotEmpty = "${duplicatiDir}/Duplicati-server.sqlite";
        };
        serviceConfig.BindReadOnlyPaths = lib.mapAttrsToList (
          target: source: "${source}:${target}"
        ) backupSources;
      };

      borgbackup-job-unraid.unitConfig.RequiresMountsFor = config.services.borgbackup.jobs.unraid.paths;
      cloudflare-dyndns = {
        wants = [ "network-online.target" ];
        after = [ "network-online.target" ];
      };
    };

    networking = {
      useDHCP = true;
      hostId = "819a6cd7";
      hostName = "sheogorath";

      # Let's avoid tailscale for unraid as it's local anyway
      hosts = {
        "192.168.1.106" = [ "unraid" ];
      };

    };

    fileSystems."/mnt/nfs/shows" = {
      device = "unraid:/mnt/user/shows";
      fsType = "nfs";
      options = [
        "x-systemd.automount"
        "noauto"
      ];
    };

    fileSystems."/mnt/nfs/movies" = {
      device = "unraid:/mnt/user/movies";
      fsType = "nfs";
      options = [
        "x-systemd.automount"
        "noauto"
      ];
    };

    # Container backend
    virtualisation = {
      oci-containers.backend = "podman";
      podman = {
        enable = true;
        autoPrune = {
          enable = true;
          dates = "weekly";
          flags = [
            "--all"
            "--volumes"
          ];
        };
      };
    };

    system.stateVersion = "25.05";
  };
}
