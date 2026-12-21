{
  config,
  lib,
  pkgs,
  ...
}:

let
  cfg = config.modules.media-server;
  group = "media";
  backend = config.virtualisation.oci-containers.backend;
  delugeDir = "${cfg.dataDir}/deluge";
  gluetunDir = "${cfg.dataDir}/gluetun";
  prowlarrBackupDir = "${cfg.backupDir}/prowlarr";
  privateDirectory = user: {
    d = {
      inherit user;
      inherit (config.users.users.${user}) group;
      mode = "0700";
    };
  };
  sharedDirectory = user: {
    d = {
      inherit user group;
      mode = "2770";
    };
  };
in
{
  options.modules.media-server = with lib.types; {
    enable = lib.mkEnableOption "A media server configuration";

    openFirewall = lib.mkEnableOption "Open the required ports in the firewall";

    dataDir = lib.mkOption {
      type = types.str;
      description = "Path where the data will be stored";
    };

    backupDir = lib.mkOption {
      type = types.str;
      description = "Parent directory for application backups.";
    };

    mediaDir = lib.mkOption {
      type = types.str;
      description = "Path where the media will be stored";
    };

    downloadDir = lib.mkOption {
      type = types.str;
      description = "Path where the download will be stored";
    };

    gluetunEnvFile = lib.mkOption {
      type = types.str;
      description = "Path to env config file for gluetun";
    };
  };

  config = lib.mkIf cfg.enable {
    users.deterministicIds = {
      deluge.uid = 942;
      prowlarr = {
        uid = 944;
        gid = 944;
      };
      seerr = {
        uid = 945;
        gid = 945;
      };
      jellyfin = {
        uid = 968;
        gid = 968;
      };
      readarr = {
        uid = 966;
        gid = 966;
      };
      media.gid = 951;
    };

    users.groups.media = { };
    users.users.deluge = {
      inherit group;
      isSystemUser = true;
    };

    users.groups.prowlarr = { };
    users.users.prowlarr = {
      group = "prowlarr";
      isSystemUser = true;
    };
    users.groups.seerr = { };
    users.users.seerr = {
      group = "seerr";
      isSystemUser = true;
    };

    virtualisation.oci-containers = {
      containers = {
        mediaserver-gluetun = {
          autoStart = true;
          image = "ghcr.io/qdm12/gluetun:v3.41.3@sha256:fa19cc76b2af13d57a8d3dc3066f2ada061b1c761b8aecf989b3877c0486e027";
          ports = [
            "8112:8112"
            "8118:8118"
            "58846:58846"
            "58946:58946"
            "58946:58946/udp"
          ];
          volumes = [
            "${gluetunDir}:/gluetun"
          ];
          extraOptions = [
            "--cap-add=NET_ADMIN"
            "--cap-add=NET_RAW"
            "--device=/dev/net/tun"
          ];
          environment = {
            HTTPPROXY = "on";
            HTTPPROXY_PORT = "8118";
          };
          environmentFiles = [ cfg.gluetunEnvFile ];
        };

        mediaserver-deluge = {
          autoStart = true;
          dependsOn = [ "mediaserver-gluetun" ];
          #TODO:  Waiting on https://github.com/linuxserver/docker-deluge/issues/229
          # image = "linuxserver/deluge:2.2.0@sha256:9ec59d3d46e51240159e147aa7c54769573c5f7e30163b0f6a6818c9992c4f8c";
          image = "linuxserver/deluge:2.2.0-r1-ls364";
          volumes = [
            "${delugeDir}:/config"
            "${cfg.downloadDir}:/downloads"
          ];
          environment = {
            PUID = toString config.users.users.deluge.uid;
            PGID = toString config.users.groups.media.gid;
            UMASK = "007";
          };
          extraOptions = [
            "--network=container:mediaserver-gluetun"
          ];
        };
      };
    };

    # Expose ports for container
    networking.firewall = lib.mkIf cfg.openFirewall {
      allowedTCPPorts = [
        8118
        58846
        58946
      ];
      allowedUDPPorts = [
        58946
      ];
    };

    # Keep tmpfiles from resetting the bind mount source to root on activation.
    systemd.tmpfiles.settings."10-prowlarr".${config.services.prowlarr.dataDir}.d =
      lib.mkForce (privateDirectory "prowlarr").d;

    systemd.tmpfiles.settings.media-server = {
      "${config.services.seerr.configDir}" = privateDirectory "seerr";
      "${prowlarrBackupDir}" = privateDirectory "prowlarr";
      "${prowlarrBackupDir}/scheduled" = privateDirectory "prowlarr";
      "${cfg.backupDir}/radarr" = privateDirectory config.services.radarr.user;
      "${cfg.backupDir}/sonarr" = privateDirectory config.services.sonarr.user;
      "${cfg.backupDir}/readarr" = privateDirectory config.services.readarr.user;

      "${delugeDir}".d = {
        inherit group;
        mode = "0700";
        user = "deluge";
      };
      "${gluetunDir}".d = {
        mode = "0700";
        user = "root";
        group = "root";
      };

      "${cfg.downloadDir}".d = {
        inherit group;
        mode = "2750";
        user = "deluge";
      };
      "${cfg.downloadDir}/completed" = sharedDirectory "deluge";
      "${cfg.downloadDir}/incomplete".d = {
        inherit group;
        mode = "0700";
        user = "deluge";
      };

      "${cfg.mediaDir}".d = {
        inherit group;
        mode = "2750";
        user = "root";
      };
      "${cfg.mediaDir}/movies" = sharedDirectory config.services.radarr.user;
      "${cfg.mediaDir}/shows" = sharedDirectory config.services.sonarr.user;
      "${cfg.mediaDir}/books" = sharedDirectory config.services.readarr.user;
      "${cfg.mediaDir}/audiobooks" = sharedDirectory "root";
    };

    services = {

      prowlarr = {
        enable = true;
        openFirewall = cfg.openFirewall;
        dataDir = "${cfg.dataDir}/prowlarr";
      };

      flaresolverr = {
        enable = true;
        port = 8191;
        openFirewall = cfg.openFirewall;
      };

      radarr = {
        inherit group;
        enable = true;
        openFirewall = cfg.openFirewall;
        dataDir = cfg.dataDir + "/radarr";
      };

      readarr = {
        inherit group;
        enable = true;
        openFirewall = cfg.openFirewall;
        dataDir = cfg.dataDir + "/readarr";
      };

      sonarr = {
        inherit group;
        enable = true;
        openFirewall = cfg.openFirewall;
        dataDir = cfg.dataDir + "/sonarr";
      };

      jellyfin = {
        inherit group;
        enable = true;
        openFirewall = cfg.openFirewall;
        dataDir = cfg.dataDir + "/jellyfin";
        package = pkgs.unstable.jellyfin;
      };

      seerr = {
        enable = true;
        port = 5055;
        openFirewall = cfg.openFirewall;
        configDir = "${cfg.dataDir}/seerr";
      };
    };

    systemd.services = {
      "${backend}-mediaserver-gluetun".unitConfig.RequiresMountsFor = [ gluetunDir ];
      "${backend}-mediaserver-deluge".unitConfig.RequiresMountsFor = [
        delugeDir
        cfg.downloadDir
      ];

      # Importers need group write access to hardlink downloads owned by Deluge.
      radarr.serviceConfig.UMask = lib.mkForce "0007";
      sonarr.serviceConfig.UMask = lib.mkForce "0007";
      readarr.serviceConfig = {
        UMask = lib.mkForce "0007";
        PrivateTmp = true;
      };
      prowlarr = {
        unitConfig.RequiresMountsFor = [
          "/var/lib/private/prowlarr"
          prowlarrBackupDir
        ];
        serviceConfig = {
          ReadWritePaths = [ prowlarrBackupDir ];
          StateDirectoryMode = "0700";
          UMask = "0077";
        };
      };
      seerr.serviceConfig = {
        ReadWritePaths = [ config.services.seerr.configDir ];
        StateDirectory = lib.mkForce null;
        UMask = "0077";
      };
      jellyfin.serviceConfig = {
        UMask = lib.mkForce "0007";
        InaccessiblePaths = [ cfg.downloadDir ];
      };
    };

    users.users.jellyfin.extraGroups = [
      "render"
      "video"
    ];

    modules.authentik.blueprints.media-server = lib.mkIf config.modules.authentik.enable ''
      version: 1
      metadata:
        name: media-server
      entries:
        - id: jellyfin-app
          model: authentik_core.application
          identifiers:
            slug: jellyfin
          attrs:
            name: Jellyfin
            slug: jellyfin
            group: media
            meta_description: Jellyfin, a streaming platform
            meta_launch_url: https://jellyfin.xgroleau.com
            meta_icon: https://cdn.jsdelivr.net/gh/selfhst/icons/svg/jellyfin.svg
            open_in_new_tab: true
            policy_engine_mode: any

        - id: jellyfin-media-binding
          model: authentik_policies.policybinding
          identifiers:
            target: !KeyOf jellyfin-app
            order: 0
          attrs:
            enabled: true
            order: 0
            negate: false
            failure_result: false
            timeout: 30
            group: !Find [authentik_core.group, [name, media]]

        - id: jellyseerr-app
          model: authentik_core.application
          identifiers:
            slug: jellyseerr
          attrs:
            name: Jellyseerr
            slug: jellyseerr
            group: media
            meta_description: Allows you to make request to add stuff on jellyfin
            meta_launch_url: https://jellyseerr.xgroleau.com
            meta_icon: https://cdn.jsdelivr.net/gh/selfhst/icons/svg/jellyseerr.svg
            open_in_new_tab: true
            policy_engine_mode: any

        - id: jellyseerr-media-binding
          model: authentik_policies.policybinding
          identifiers:
            target: !KeyOf jellyseerr-app
            order: 0
          attrs:
            enabled: true
            order: 0
            negate: false
            failure_result: false
            timeout: 30
            group: !Find [authentik_core.group, [name, media]]
    '';
  };
}
