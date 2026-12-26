#!/usr/bin/env bash
set -euo pipefail
umask 077

script_dir=$(cd -- "$(dirname -- "$0")" && pwd)
# shellcheck source=scripts/migration-common.sh
source "$script_dir/migration-common.sh"

if [[ $# != 2 ]]; then
    echo 'Usage: sudo scripts/migrate-pi.sh user@STORAGE /path/to/migration-data' >&2
    exit 2
fi
storage_host=$1
store=$2
check_store_path "$store"
setup_transport "$storage_host"
[[ $(hostname -s) == homelab-minecraft && $(dpkg --print-architecture) == arm64 ]] || fail 'Run on the ARM64 destination homelab-minecraft.'
[[ -f /etc/systemd/system/cliff.service && -x /opt/cliff/cliff ]] || fail 'Install destination Cliff first.'

remote() { "${transport[@]}" "$storage_host" "$@"; }
verification=$store/verification
exec 9>/run/lock/cliff-pi-transfer.lock
flock -n 9 || fail 'Another migration process is already running.'

assert_destination_stopped() {
    local state sockets
    state=$(systemctl show -p ActiveState --value cliff.service)
    [[ $state == inactive || $state == failed ]] || fail "Destination Cliff is $state."
    if systemctl is-enabled --quiet cliff.service; then
        fail 'Keep the destination Cliff unit disabled during migration.'
    fi
    sockets=$(ss -H -ltn | awk '{print $4}')
    if grep -Eq ':(25565|25566)$' <<< "$sockets" || pgrep -u cliff -x 'java|playit|playit-cli|cliff' >/dev/null; then
        fail 'Destination Minecraft, Playit or Cliff is still running.'
    fi
}

remote_seal() {
    remote "sudo -n bash -s -- $store" <<'REMOTE'
set -euo pipefail
store=$1
[[ $(realpath -- "$store") == "$store" && $(stat -c '%u:%a' "$store") == 0:700 ]]
cd "$store/verification"
sha256sum --check --quiet --strict seal.sha256 >/dev/null 2>&1
sha256sum < seal.sha256
REMOTE
}

assert_destination_stopped
seal=$(remote_seal) || fail 'The storage host does not have a verified migration copy.'
source_identity=$(remote "sudo -n cat $verification/source")
check_source_identity "$source_identity"
read -r source_id source_uid source_gid <<< "$source_identity"
[[ $source_id != "$(cat /etc/machine-id)" ]] || fail 'The destination has the same machine identity as the original source.'

marker=/var/lib/.cliff-pi-migration-source
for tree in "${migration_trees[@]}"; do
    [[ -d $tree && $(realpath -- "$tree") == "$tree" ]] || fail "Invalid local destination tree $tree."
    if [[ ! -e $marker && -n $(find "$tree" -mindepth 1 -maxdepth 1 -print -quit) ]]; then
        fail "Initial destination $tree must be empty."
    fi
done
if [[ -f $marker ]]; then
    [[ $(cat "$marker") == "$source_id" ]] || fail 'The destination already contains a replica of a different source.'
else
    printf '%s\n' "$source_id" > "$marker"
fi

manifest=$(mktemp)
trap 'unlink "$manifest"' EXIT
remote "sudo -n cat $verification/data.sha256" > "$manifest"
[[ -s $manifest ]] || fail 'The storage file manifest is empty.'
transfer_options+=("--usermap=$source_uid:$(id -u cliff)" "--groupmap=$source_gid:$(id -g cliff)" '--rsync-path=sudo -n rsync')
for tree in "${migration_trees[@]}"; do
    printf 'Restoring %s\n' "$tree"
    rsync "${transfer_options[@]}" --checksum --partial-dir=.migration-partial --delete-delay --stats "$storage_host:$store/data$tree/" "$tree/"
    differences=$(rsync "${transfer_options[@]}" --dry-run --delete --out-format='%i' "$storage_host:$store/data$tree/" "$tree/")
    [[ -z $differences ]] || fail "Directory or metadata differences remain in $tree."
done
check_manifest / "$manifest"
check_payload ''
assert_destination_stopped
[[ $(remote_seal) == "$seal" ]] || fail 'The migration copy changed during restoration. Run the restore again.'
printf '%s\n' 'Restored and verified the files. Start Cliff after configuring its dashboard bind address.'
