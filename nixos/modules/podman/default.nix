{
  config,
  lib,
  ...
}:

let
  oci = config.virtualisation.oci-containers;
  storageDir = "/var/lib/containers";
  rootful = lib.filter (container: container.podman.user or "root" == "root") (
    lib.attrValues oci.containers
  );
  units = [
    "podman"
    "podman-prune"
  ]
  ++ lib.optionals (oci.backend == "podman") (map (container: container.serviceName) rootful);
in
{
  config = lib.mkIf (config.modules.preservation.enable && config.virtualisation.podman.enable) {
    preservation.preserveAt."/state".directories = [ storageDir ];

    systemd.services = lib.genAttrs units (_: {
      unitConfig.RequiresMountsFor = [ storageDir ];
    });
  };
}
