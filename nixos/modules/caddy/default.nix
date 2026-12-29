{
  config,
  lib,
  ...
}:

let
  permissions = {
    inherit (config.services.caddy) user group;
    mode = "0750";
  };
  cfg = config.modules.caddy;
  crowdsecEnabled = config.services.crowdsec.enable;
  accessLogMode = "0640";
  accessLogPath =
    host:
    let
      name = lib.replaceStrings [ "/" " " ] [ "_" "_" ] host;
    in
    "${config.services.caddy.logDir}/access-${name}.log";
in
{

  options.modules.caddy = with lib.types; {
    enable = lib.mkEnableOption "Caddy server as an easy to use reverse proxy";

    openFirewall = lib.mkEnableOption "Open the required ports in the firewall";

    email = lib.mkOption {
      type = types.str;
      description = "Email to contact if there is an issue with the certificate";
    };

    dataDir = lib.mkOption {
      type = types.str;
      description = "Path to where the data will be stored";
    };

    reverseProxies = lib.mkOption {
      type = types.attrsOf types.str;
      default = { };
      example = literalExpression ''
        {
          "some.example.com"="192.168.1.100:8080";
        };
      '';
      description = lib.mdDoc ''
        Declarative specification of reverse proxies hosted by Caddy.
      '';
    };
  };

  config = lib.mkIf cfg.enable {
    services.caddy = {
      enable = true;
      dataDir = cfg.dataDir;
      email = cfg.email;

      virtualHosts = lib.mapAttrs (addr: target: {
        serverAliases = [ "www.${addr}" ];
        logFormat = lib.mkIf crowdsecEnabled ''
          output file ${accessLogPath addr} {
            mode ${accessLogMode}
          }
        '';
        extraConfig = ''
          reverse_proxy ${target}
        '';
      }) cfg.reverseProxies;
    };

    networking.firewall = lib.mkIf cfg.openFirewall {
      allowedTCPPorts = [
        80
        443
      ];
    };

    systemd.services.caddy.serviceConfig.StateDirectoryMode = permissions.mode;

    # Caddy only picks up file mode changes when it reopens the log writer.
    systemd.services.caddy.restartTriggers = lib.mkIf crowdsecEnabled [ accessLogMode ];

    modules.preservation.services.directories.caddy = permissions // {
      directory = cfg.dataDir;
    };

    systemd.tmpfiles.settings.caddy = {
      # CrowdSec also opens logs left behind by retired virtual hosts.
      ${accessLogPath "*"}.z = lib.mkIf crowdsecEnabled {
        mode = accessLogMode;
        group = config.services.caddy.group;
      };
    };
  };
}
