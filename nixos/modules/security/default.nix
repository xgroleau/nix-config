{
  config,
  lib,
  options,
  pkgs,
  ...
}:

let
  cfg = config.modules.security;
  crowdsecDir = "/var/lib/crowdsec";
  fail2banDir = "/var/lib/fail2ban";
  registrationDir = "/var/lib/crowdsec-firewall-bouncer-register";
  caddyEnabled = config.services.caddy.enable;
in
{
  options.modules.security = {
    enable = lib.mkEnableOption "server security hardening";

    trustedCidrs = lib.mkOption {
      type = lib.types.listOf lib.types.str;
      default = [
        "10.0.0.0/8"
        "172.16.0.0/12"
        "192.168.0.0/16"
        "100.64.0.0/10"
        "fc00::/7"
        "fe80::/10"
      ];
      description = "CIDR ranges that should not be banned by fail2ban or CrowdSec.";
    };

    crowdsec.enable = lib.mkEnableOption "CrowdSec threat detection and remediation";

    fail2ban.enable = lib.mkEnableOption "fail2ban SSH protection";
  };

  config = lib.mkIf cfg.enable (
    lib.mkMerge [
      {
        services.openssh.settings = lib.mkIf config.services.openssh.enable {
          LoginGraceTime = lib.mkDefault "30s";
          MaxAuthTries = lib.mkDefault 3;
          PermitRootLogin = lib.mkDefault "prohibit-password";
        };
      }

      (lib.mkIf cfg.crowdsec.enable {
        users.deterministicIds.crowdsec = {
          uid = 989;
          gid = 989;
        };

        services.crowdsec = {
          enable = true;
          # TODO: re-enable once https://github.com/NixOS/nixpkgs/pull/446307 lands
          autoUpdateService = false;

          hub.collections = [
            "crowdsecurity/linux"
            "crowdsecurity/sshd"
          ]
          ++ lib.optionals caddyEnabled [
            "crowdsecurity/caddy"
          ];

          settings = {
            # TODO: drop once https://github.com/NixOS/nixpkgs/pull/446307 lands —
            # module currently fails to evaluate when this is null (the default).
            lapi.credentialsFile = "${crowdsecDir}/state/local_api_credentials.yaml";
            general.api.server.enable = true;
          };

          localConfig = {
            acquisitions = [
              {
                source = "journalctl";
                journalctl_filter = [
                  "_SYSTEMD_UNIT=sshd.service"
                ];
                labels.type = "syslog";
              }
            ]
            ++ lib.optionals caddyEnabled [
              {
                source = "file";
                filenames = [ "${config.services.caddy.logDir}/access-*.log" ];
                force_inotify = true;
                labels.type = "caddy";
              }
            ];

            postOverflows.s01Whitelist = [
              {
                name = "local/trusted-networks";
                description = "Do not ban local, private, or tailnet addresses.";
                whitelist = {
                  reason = "trusted local networks";
                  cidr = cfg.trustedCidrs;
                };
              }
            ];
          };
        }
        // lib.optionalAttrs (options.services.crowdsec ? openFirewall) {
          openFirewall = false;
        };

        # TODO: remove once https://github.com/NixOS/nixpkgs/pull/446307 lands.
        systemd.services.crowdsec.serviceConfig.DynamicUser = lib.mkForce false;
        systemd.services.crowdsec-firewall-bouncer-register.serviceConfig.DynamicUser = lib.mkForce false;

        # TODO: remove once https://github.com/NixOS/nixpkgs/issues/526506 is fixed
        systemd.services.crowdsec-firewall-bouncer.after = [
          "crowdsec-firewall-bouncer-register.service"
        ];

        # TODO: remove once https://github.com/NixOS/nixpkgs/pull/446307 lands.
        environment.etc."crowdsec/config.yaml".source =
          (pkgs.formats.yaml { }).generate "crowdsec-config.yaml"
            config.services.crowdsec.settings.general;

        services.crowdsec-firewall-bouncer = {
          enable = true;
          settings = {
            update_frequency = "10s";
            log_level = "info";
          };
        };

        users.users.crowdsec.extraGroups = lib.mkIf caddyEnabled [ config.services.caddy.group ];
        systemd.services.crowdsec.after = lib.mkIf caddyEnabled [ "caddy.service" ];
      })

      (lib.mkIf (cfg.crowdsec.enable && config.modules.preservation.services.enable) {
        preservation.preserveAt."/services".directories = [
          {
            directory = crowdsecDir;
            user = "crowdsec";
            group = "crowdsec";
            mode = "0755";
          }
          {
            directory = registrationDir;
            user = "crowdsec";
            group = "crowdsec";
            mode = "0755";
          }
        ];

        systemd.services.crowdsec.unitConfig = {
          RequiresMountsFor = [ crowdsecDir ];
          AssertPathIsMountPoint = crowdsecDir;
          AssertFileNotEmpty = "${crowdsecDir}/state/local_api_credentials.yaml";
        };
        systemd.services.crowdsec-firewall-bouncer-register.unitConfig = {
          RequiresMountsFor = [
            registrationDir
            crowdsecDir
          ];
          AssertPathIsMountPoint = registrationDir;
          AssertFileNotEmpty = "${registrationDir}/api-key.cred";
        };
        systemd.services.crowdsec-firewall-bouncer.unitConfig.RequiresMountsFor = [
          crowdsecDir
          registrationDir
        ];
      })

      (lib.mkIf (cfg.fail2ban.enable && config.modules.preservation.enable) {
        preservation.preserveAt."/state".directories = [
          {
            directory = fail2banDir;
            mode = "0750";
          }
        ];
        # The first live switch must reopen SQLite on the new mount.
        systemd.services.fail2ban.unitConfig.RequiresMountsFor = [ fail2banDir ];
      })

      (lib.mkIf cfg.fail2ban.enable {
        services.fail2ban = {
          enable = true;
          bantime = "1h";
          maxretry = 5;
          ignoreIP = cfg.trustedCidrs;

          bantime-increment = {
            enable = true;
            maxtime = "1w";
            rndtime = "10m";
          };

          daemonSettings.Definition.logtarget = "/var/log/fail2ban/fail2ban.log";

          jails = {
            sshd.settings = {
              mode = "aggressive";
              findtime = "10m";
              bantime = "1h";
              maxretry = 3;
            };

            recidive.settings = {
              enabled = true;
              filter = "recidive";
              logpath = "/var/log/fail2ban/fail2ban.log";
              findtime = "1d";
              bantime = "1w";
              maxretry = 5;
              banaction = "%(banaction_allports)s";
            };
          };
        };
      })
    ]
  );
}
