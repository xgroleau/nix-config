{
  config,
  lib,
  ...
}:

let
  preserveServices = config.modules.preservation.services.enable;
  permissions = {
    inherit (config.services.ntfy-sh) user group;
    mode = "0750";
  };
  cfg = config.modules.ntfy;
in
{

  imports = [ ];

  options.modules.ntfy = with lib.types; {
    enable = lib.mkEnableOption "Enables the ntfy module to notify services";

    url = lib.mkOption {
      type = types.str;
      description = "Url of ntfy";
    };

    envFile = lib.mkOption {
      type = with lib.types; nullOr path;
      default = null;
      example = "/run/secrets/ntfy";
      description = "Path to the environment file";
    };

    dataDir = lib.mkOption {
      type = types.str;
      description = "Path to where the cache data will be stored";
    };

    port = lib.mkOption {
      type = types.port;
      default = 8080;
      description = "the port for http access";
    };

  };

  config = lib.mkIf cfg.enable {
    users.deterministicIds.ntfy-sh = {
      uid = 969;
      gid = 969;
    };

    systemd.services.ntfy-sh = {
      serviceConfig.ReadWritePaths = [ cfg.dataDir ];
      unitConfig = {
        RequiresMountsFor = [ cfg.dataDir ];
        AssertPathIsMountPoint = lib.mkIf preserveServices cfg.dataDir;
        AssertFileNotEmpty = lib.mkIf preserveServices "${cfg.dataDir}/auth.db";
      };
    };
    services.ntfy-sh = {
      enable = true;
      environmentFile = cfg.envFile;
      settings = {
        base-url = cfg.url;
        listen-http = ":${toString cfg.port}";
        auth-file = "${cfg.dataDir}/auth.db";
        auth-default-access = "deny-all";
        cache-file = "${cfg.dataDir}/cache/cache.db";
        attachment-cache-dir = "${cfg.dataDir}/cache/attachments";
        enable-login = true;
        enable-reservations = true;
      };

    };

    preservation.preserveAt = lib.mkIf preserveServices {
      "/services".directories = [ (permissions // { directory = cfg.dataDir; }) ];
    };

    systemd.tmpfiles.settings.ntfy = {
      "${cfg.dataDir}".d = lib.mkIf (!preserveServices) permissions;

      "${cfg.dataDir}/cache" = {
        d = {
          mode = "0750";
          user = config.services.ntfy-sh.user;
          group = config.services.ntfy-sh.group;
        };
      };
      "${cfg.dataDir}/cache/attachments" = {
        d = {
          mode = "0750";
          user = config.services.ntfy-sh.user;
          group = config.services.ntfy-sh.group;
        };
      };
    };
  };
}
