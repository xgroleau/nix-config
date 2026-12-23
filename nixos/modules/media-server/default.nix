{
  config,
  lib,
  pkgs,
  ...
}:

let
  cfg = config.modules.media-server;
  inherit (config.modules.preservation) servicesDir;
  inherit (config.services)
    jellyfin
    radarr
    readarr
    sonarr
    seerr
    ;
  group = "media";
  backend = config.virtualisation.oci-containers.backend;
  delugeDir = "/var/lib/deluge";
  gluetunDir = "/var/lib/gluetun";
  prowlarrDir = "/var/lib/private/prowlarr";
  prowlarrBackupDir = "${cfg.backupDir}/prowlarr";
  privateDirectory = user: {
    d = {
      inherit user;
      inherit (config.users.users.${user}) group;
      mode = "0700";
    };
  };
  stateDirectory = user: directory: (privateDirectory user).d // { inherit directory; };
  directories = [
    (stateDirectory "deluge" delugeDir)
    (stateDirectory "root" gluetunDir)
    (stateDirectory "jellyfin" jellyfin.dataDir)
    (
      (stateDirectory "prowlarr" prowlarrDir)
      // {
        configureParent = true;
        parent.mode = "0700";
      }
    )
    (stateDirectory "radarr" radarr.dataDir)
    (stateDirectory "readarr" readarr.dataDir)
    (stateDirectory "seerr" seerr.configDir)
    (stateDirectory "sonarr" sonarr.dataDir)
  ];
  # Starting with an empty bind mount would initialize a new library.
  requireState =
    directory: file:
    lib.optionalAttrs (servicesDir != null) {
      AssertPathIsMountPoint = directory;
      AssertFileNotEmpty = "${directory}/${file}";
    };
  importerDependencies = [
    "network-online.target"
    "${backend}-mediaserver-deluge.service"
  ];
  importerService = directory: database: {
    wants = importerDependencies;
    after = importerDependencies;
    unitConfig = requireState directory database // {
      RequiresMountsFor = [
        cfg.mediaDir
        cfg.downloadDir
        cfg.backupDir
      ];
    };
    # Importers need group write access to hardlink downloads owned by Deluge.
    serviceConfig.UMask = lib.mkForce "0007";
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

    stateDirectories = lib.mkOption {
      type = listOf path;
      readOnly = true;
      description = "Service state directories included in media backups.";
    };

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
    modules.media-server.stateDirectories = lib.catAttrs "directory" directories;

    preservation.preserveAt = lib.mkIf (servicesDir != null) {
      ${servicesDir} = { inherit directories; };
    };

    # The service modules already create these mount points.
    systemd.tmpfiles.settings.preservation = lib.mkIf (servicesDir != null) (
      lib.genAttrs [
        readarr.dataDir
        radarr.dataDir
        seerr.configDir
        jellyfin.dataDir
        delugeDir
        gluetunDir
      ] (_: lib.mkForce { })
    );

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
          # image = "linuxserver/deluge:2.2.0@sha256:3556f1100d9ea06c26db0daf3cf395eb615355fde0526cdbf5520114be457752";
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

    systemd.tmpfiles.settings.media-server = {
      "${seerr.configDir}" = privateDirectory "seerr";
      "${prowlarrBackupDir}" = privateDirectory "prowlarr";
      "${prowlarrBackupDir}/scheduled" = privateDirectory "prowlarr";
      "${cfg.backupDir}/radarr" = privateDirectory radarr.user;
      "${cfg.backupDir}/sonarr" = privateDirectory sonarr.user;
      "${cfg.backupDir}/readarr" = privateDirectory readarr.user;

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
      "${cfg.mediaDir}/movies" = sharedDirectory radarr.user;
      "${cfg.mediaDir}/shows" = sharedDirectory sonarr.user;
      "${cfg.mediaDir}/books" = sharedDirectory readarr.user;
      "${cfg.mediaDir}/audiobooks" = sharedDirectory "root";
    };

    services = {

      prowlarr = {
        enable = true;
        openFirewall = cfg.openFirewall;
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
        dataDir = "/var/lib/radarr";
      };

      readarr = {
        inherit group;
        enable = true;
        openFirewall = cfg.openFirewall;
        dataDir = "/var/lib/readarr";
      };

      sonarr = {
        inherit group;
        enable = true;
        openFirewall = cfg.openFirewall;
        dataDir = "/var/lib/sonarr";
      };

      jellyfin = {
        inherit group;
        enable = true;
        openFirewall = cfg.openFirewall;
        # Jellyfin's library records contain absolute paths under this directory.
        dataDir = cfg.dataDir + "/jellyfin";
        package = pkgs.unstable.jellyfin;
      };

      seerr = {
        enable = true;
        port = 5055;
        openFirewall = cfg.openFirewall;
        configDir = "/var/lib/seerr";
      };
    };

    systemd.services = {
      "${backend}-mediaserver-gluetun".unitConfig = {
        RequiresMountsFor = [ gluetunDir ];
        AssertPathIsMountPoint = lib.mkIf (servicesDir != null) gluetunDir;
      };
      "${backend}-mediaserver-deluge" = {
        unitConfig = requireState delugeDir "core.conf" // {
          RequiresMountsFor = [
            delugeDir
            cfg.downloadDir
          ];
        };
        # The container starts before the web API. A timeout should still let importers start.
        serviceConfig.ExecStartPost =
          "-${lib.getExe pkgs.curl} --silent --show-error --fail --output /dev/null"
          + " --retry 30 --retry-all-errors --retry-delay 1 --retry-max-time 30 --max-time 2"
          + " http://127.0.0.1:8112/";
      };

      radarr = importerService radarr.dataDir "radarr.db";
      sonarr = importerService sonarr.dataDir "sonarr.db";
      readarr = lib.mkMerge [
        (importerService readarr.dataDir "readarr.db")
        {
          unitConfig.RequiresMountsFor = [ readarr.dataDir ];
          serviceConfig.PrivateTmp = true;
        }
      ];
      prowlarr = {
        wants = [ "network-online.target" ];
        after = [ "network-online.target" ];
        unitConfig = requireState prowlarrDir "prowlarr.db" // {
          RequiresMountsFor = [
            prowlarrDir
            prowlarrBackupDir
          ];
        };
        serviceConfig = {
          ReadWritePaths = [ prowlarrBackupDir ];
          StateDirectoryMode = "0700";
          UMask = "0077";
        };
      };
      seerr.unitConfig = requireState seerr.configDir "db/db.sqlite3";
      seerr.serviceConfig = {
        ReadWritePaths = [ seerr.configDir ];
        StateDirectory = lib.mkForce null;
        UMask = "0077";
      };
      jellyfin = {
        unitConfig = requireState jellyfin.dataDir "data/jellyfin.db" // {
          RequiresMountsFor = [
            jellyfin.dataDir
            cfg.mediaDir
          ];
        };
        serviceConfig = {
          UMask = lib.mkForce "0007";
          InaccessiblePaths = [ cfg.downloadDir ];
        };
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
