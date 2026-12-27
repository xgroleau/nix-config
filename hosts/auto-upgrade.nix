{ config, ... }:
{
  system.autoUpgrade = {
    enable = true;
    flake = "github:xgroleau/nix-dotfiles#${config.networking.hostName}";
    dates = "daily";
    randomizedDelaySec = "5min";
    allowReboot = false;
  };
}
