{
  config,
  lib,
  ...
}:
let
  services = config.modules.preservation.services;
  preserved = lib.optionals services.enable (
    map (dir: dir.directory) (lib.attrValues services.directories)
  );
in
{
  imports = [
    ./snapshots.nix
    ./borg.nix
  ];

  options.modules.backups = {
    enable = lib.mkEnableOption "coordinated ZFS backup snapshots";
    paths = lib.mkOption {
      type = lib.types.listOf lib.types.path;
      default = [ ];
      description = "Directories included in every backup.";
      apply =
        paths:
        let
          unique = lib.unique paths;
          covered = path: lib.any (parent: lib.hasPrefix "${parent}/" path) unique;
        in
        lib.sort builtins.lessThan (lib.filter (path: !covered path) unique);
    };
    fileSystems = lib.mkOption {
      type = lib.types.listOf lib.types.path;
      default = [ ];
      description = "ZFS mount points to snapshot together.";
    };
    stopDuringSnapshot = lib.mkOption {
      type = lib.types.listOf lib.types.str;
      default = [ ];
      description = "Services to stop only while taking the snapshot.";
    };
  };

  config.lib.backups.servicePath =
    path:
    if lib.any (dir: path == dir || lib.hasPrefix "${dir}/" path) preserved then
      "${config.preservation.preserveAt."/services".persistentStoragePath}${path}"
    else
      path;
}
