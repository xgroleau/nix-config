{
  config,
  lib,
  pkgs,
  ...
}:

let
  cfg = config.modules.backups;
  sources = lib.genAttrs cfg.paths config.lib.backups.servicePath;
  covered = path: lib.any (root: path == root || lib.hasPrefix "${root}/" path) cfg.fileSystems;
  datasets = lib.genAttrs cfg.fileSystems (path: config.fileSystems.${path}.device);
  pools = map (dataset: lib.head (lib.splitString "/" dataset)) (lib.attrValues datasets);

  snapshots = pkgs.writeShellApplication {
    name = "backup-snapshots";
    runtimeInputs = [
      config.boot.zfs.package
      pkgs.coreutils
      pkgs.util-linux
      pkgs.systemd
    ];
    runtimeEnv = {
      inherit (cfg) fileSystems;
      inherit datasets sources;
      writers = lib.unique cfg.stopDuringSnapshot;
    };
    text = builtins.readFile ./snapshots.sh;
  };
in
{
  config = lib.mkIf cfg.enable {
    assertions = [
      {
        assertion = cfg.paths != [ ] && lib.all covered (lib.attrValues sources);
        message = "Backup directories must resolve to a configured snapshot filesystem.";
      }
      {
        assertion =
          lib.length (lib.unique pools) == 1
          && lib.all (path: config.fileSystems.${path}.fsType == "zfs") cfg.fileSystems;
        message = "Backup filesystems must be ZFS datasets on the same pool.";
      }
    ];

    lib.backups.mountSnapshot = "${lib.getExe snapshots} prepare";
    lib.backups.releaseSnapshot = "${lib.getExe snapshots} cleanup";
  };
}
