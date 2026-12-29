{
  config,
  lib,
  pkgs,
  ...
}:

let
  cfg = config.modules.media-server;
  preserveServices = config.modules.preservation.services.enable;
  servicesDir = config.preservation.preserveAt."/services".persistentStoragePath;
  preserveState = config.modules.preservation.enable;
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
  prowlarrBackupDir = "${cfg.backupDir}/prowlarr";
  privateDirectory = user: {
    inherit user;
    inherit (config.users.users.${user}) group;
    mode = "0700";
  };
  stateDirectory = user: directory: privateDirectory user // { inherit directory; };
  serviceDirectory = user: directory: stateDirectory user directory // { fallback = "service"; };
  stateDirectories = {
    "${backend}-mediaserver-deluge" = stateDirectory "deluge" delugeDir;
    "${backend}-mediaserver-gluetun" = stateDirectory "root" gluetunDir;
    jellyfin = serviceDirectory jellyfin.user jellyfin.dataDir;
    prowlarr = serviceDirectory "prowlarr" "/var/lib/private/prowlarr" // {
      parentMode = "0700";
    };
    radarr = serviceDirectory radarr.user radarr.dataDir;
    readarr = serviceDirectory readarr.user readarr.dataDir;
    seerr = stateDirectory "seerr" seerr.configDir;
    sonarr = serviceDirectory sonarr.user sonarr.dataDir;
  };
  importerDependencies = [
    "network-online.target"
    "${backend}-mediaserver-deluge.service"
  ];
  importerService = {
    wants = importerDependencies;
    after = importerDependencies;
    unitConfig.RequiresMountsFor = [
      cfg.mediaDir
      cfg.downloadDir
      cfg.backupDir
    ];
    # Importers need group write access to hardlink downloads owned by Deluge.
    serviceConfig.UMask = lib.mkForce "0007";
  };
  sharedDirectory = user: {
    inherit user group;
    mode = "2770";
  };
in
{
  options.modules.media-server = with lib.types; {
    enable = lib.mkEnableOption "A media server configuration";

    openFirewall = lib.mkEnableOption "Open the required ports in the firewall";

    backupPaths = lib.mkOption {
      type = listOf path;
      readOnly = true;
      description = "Paths to back up for the media services.";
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
    modules.media-server.backupPaths = lib.sort builtins.lessThan (
      map ({ directory, ... }: if preserveServices then "${servicesDir}${directory}" else directory) (
        lib.attrValues stateDirectories
      )
    );

    modules.preservation.services.directories = stateDirectories;

    preservation.preserveAt."/state" = lib.mkIf preserveState {
      directories = [ (stateDirectory jellyfin.user jellyfin.cacheDir) ];
    };

    # The service modules already create these mount points.
    systemd.tmpfiles.settings.preservation = lib.genAttrs (
      lib.optionals preserveServices [
        readarr.dataDir
        radarr.dataDir
        jellyfin.dataDir
      ]
      ++ lib.optional preserveState jellyfin.cacheDir
    ) (_: lib.mkForce { });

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
          image = "ghcr.io/qdm12/gluetun:v3.41.4@sha256:b395fc6795b153dbbbee49e30a44b3684dc111e924d4ccdf0b48d9c42a40a3f6";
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
          # image = "linuxserver/deluge:2.2.0@sha256:be7e2533d8dab5dca054352016393033a333c7162e7a3e5fb2c84104af21dae3";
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
      "${prowlarrBackupDir}".d = privateDirectory "prowlarr";
      "${prowlarrBackupDir}/scheduled".d = privateDirectory "prowlarr";
      "${cfg.backupDir}/radarr".d = privateDirectory radarr.user;
      "${cfg.backupDir}/sonarr".d = privateDirectory sonarr.user;
      "${cfg.backupDir}/readarr".d = privateDirectory readarr.user;

      "${cfg.downloadDir}".d = {
        inherit group;
        mode = "2750";
        user = "deluge";
      };
      "${cfg.downloadDir}/completed".d = sharedDirectory "deluge";
      "${cfg.downloadDir}/incomplete".d = privateDirectory "deluge";

      "${cfg.mediaDir}".d = {
        inherit group;
        mode = "2750";
        user = "root";
      };
      "${cfg.mediaDir}/movies".d = sharedDirectory radarr.user;
      "${cfg.mediaDir}/shows".d = sharedDirectory sonarr.user;
      "${cfg.mediaDir}/books".d = sharedDirectory readarr.user;
      "${cfg.mediaDir}/audiobooks".d = sharedDirectory "root";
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
      "${backend}-mediaserver-deluge" = {
        unitConfig.RequiresMountsFor = [ cfg.downloadDir ];
        # The container starts before the web API. A timeout should still let importers start.
        serviceConfig.ExecStartPost =
          "-${lib.getExe pkgs.curl} --silent --show-error --fail --output /dev/null"
          + " --retry 30 --retry-all-errors --retry-delay 1 --retry-max-time 30 --max-time 2"
          + " http://127.0.0.1:8112/";
      };

      radarr = importerService;
      sonarr = importerService;
      readarr = lib.mkMerge [
        importerService
        { serviceConfig.PrivateTmp = true; }
      ];
      prowlarr = {
        wants = [ "network-online.target" ];
        after = [ "network-online.target" ];
        unitConfig.RequiresMountsFor = [ prowlarrBackupDir ];
        serviceConfig = {
          ReadWritePaths = [ prowlarrBackupDir ];
          StateDirectoryMode = "0700";
          UMask = "0077";
        };
      };
      seerr.serviceConfig = {
        ReadWritePaths = [ seerr.configDir ];
        StateDirectory = lib.mkForce null;
        UMask = "0077";
      };
      jellyfin = {
        unitConfig.RequiresMountsFor = [ cfg.mediaDir ];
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
