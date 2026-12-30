# shellcheck shell=bash

declare -ar fileSystems writers
declare -Ar datasets sources

verify_filesystems() {
    local path host self
    host=$(readlink /proc/1/ns/mnt)
    self=$(readlink /proc/self/ns/mnt)
    [[ "$host" != "$self" ]]
    mount --make-rprivate /

    for path in "${fileSystems[@]}"; do
        [[ "$(findmnt -nro SOURCE -M "$path")" == "${datasets[$path]}" ]]
    done
}

stop_services() {
    local unit
    for unit in "${writers[@]}"; do
        [[ "$(systemctl show -p LoadState --value "$unit")" == loaded ]]
        case "$(systemctl show -p ActiveState --value "$unit")" in
            active)
                # ExecStopPost needs the marker even if stop is interrupted.
                touch "$RUNTIME_DIRECTORY/$unit"
                systemctl stop "$unit"
                [[ "$(systemctl show -p ActiveState --value "$unit")" == inactive ]]
                ;;
            inactive) ;;
            *) echo "Unexpected state for $unit" >&2; return 1 ;;
        esac
    done
}

resume_services() {
    local unit marker status=0
    for unit in "${writers[@]}"; do
        marker="$RUNTIME_DIRECTORY/$unit"
        [[ -e "$marker" ]] || continue
        if systemctl start "$unit" && systemctl is-active --quiet "$unit"; then
            rm "$marker" || status=1
        else
            status=1
        fi
    done
    return "$status"
}

mount_snapshots() {
    local path
    for path in "${fileSystems[@]}"; do
        mount -in -t zfs -o ro "${datasets[$path]}@$snapshot_name" "$path"
    done

    # Existing preservation binds still point at the live datasets.
    for path in "${!sources[@]}"; do
        if [[ "$path" != "${sources[$path]}" ]]; then
            mount -n --bind "${sources[$path]}" "$path"
        fi
    done
}

verify_mounts() {
    local path source
    for path in "${!sources[@]}"; do
        [[ -d "$path" ]]
        source=$(findmnt -nro SOURCE --nofsroot -O ro -T "$path")
        if [[ "$source" != *@"$snapshot_name" ]]; then
            echo "Missing read-only snapshot for $path" >&2
            return 1
        fi
    done
}

prepare() {
    verify_filesystems
    trap resume_services EXIT
    stop_services
    zfs snapshot "${snapshots[@]}"
    resume_services
    trap - EXIT

    mount_snapshots
    verify_mounts
}

# ExecStopPost runs after the private mounts are gone, even on failure.
cleanup() {
    local snapshot status=0
    resume_services || status=1
    for snapshot in "${snapshots[@]}"; do
        if [[ "$SERVICE_RESULT" == success ]] || zfs list -H -t snapshot "$snapshot" >/dev/null 2>&1; then
            zfs destroy "$snapshot" || status=1
        fi
    done
    return "$status"
}

: "${fileSystems[0]:?Missing snapshot configuration}" "${RUNTIME_DIRECTORY:?}"
[[ "$INVOCATION_ID" =~ ^[0-9a-f]{32}$ ]]
snapshot_name="backup-$INVOCATION_ID"
snapshots=()
for path in "${fileSystems[@]}"; do
    snapshots+=("${datasets[$path]}@$snapshot_name")
done

case "$1" in
    prepare) prepare ;;
    cleanup) cleanup ;;
    *) echo "Usage: $0 prepare|cleanup" >&2; exit 1 ;;
esac
