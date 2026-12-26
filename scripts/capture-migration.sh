#!/usr/bin/env bash
set -euo pipefail
umask 077

script_dir=$(cd -- "$(dirname -- "$0")" && pwd)
# shellcheck source=scripts/migration-common.sh
source "$script_dir/migration-common.sh"

usage() {
    echo 'Usage: sudo scripts/capture-migration.sh {capture|repair} user@SOURCE /path/to/migration-data' >&2
    echo '       sudo scripts/capture-migration.sh verify /path/to/migration-data' >&2
    exit 2
}

case "${1:-}" in
    capture|repair) [[ $# == 3 ]] || usage ;;
    verify) [[ $# == 2 ]] || usage ;;
    *) usage ;;
esac
mode=$1
store=${!#}
check_store_path "$store"
[[ $EUID == 0 && $(realpath -m -- "$store") == "$store" ]] || fail 'Run as root and use a storage path without symlinks.'

if [[ $mode == verify ]]; then
    [[ -d $store && $(stat -c '%u:%a' "$store") == 0:700 ]] || fail 'The private migration directory is unavailable.'
else
    setup_transport "$2"
    source_host=$2
    if [[ ! -e $store ]]; then install -d -o root -g root -m 0700 "$store"; fi
    [[ -d $store && $(stat -c '%u:%a' "$store") == 0:700 ]] || fail 'The migration directory must be owned by root with mode 0700.'
    install -d -m 0700 "$store/verification"
fi
verification=$store/verification
exec 9>"$verification/lock"
flock -n 9 || fail 'A migration capture or verification is already running.'

if [[ $mode == verify ]]; then
    check_manifest "$verification" "$verification/seal.sha256"
    hash_tree "$store/data" | cmp -s - "$verification/data.sha256" || fail 'The stored data tree differs from its manifest.'
    hash_tree "$store/reference" | cmp -s - "$verification/reference.sha256" || fail 'The stored service reference differs from its manifest.'
    check_payload "$store/data"
    printf 'Offline copy verified from %s\n' "$store"
    exit 0
fi

remote() { "${transport[@]}" "$source_host" "$@"; }
assert_quiet_source() {
    remote 'sudo -n bash -s' <<'REMOTE'
set -euo pipefail
sockets=$(ss -H -ltn | awk '{print $4}')
if grep -Eq ':(25565|25566)$' <<< "$sockets" || pgrep -u cliff -x java >/dev/null; then
    echo 'Stop Minecraft cleanly before capturing the final migration data.' >&2
    exit 1
fi
for suffix in -journal -wal -shm; do
    if [[ -e /var/lib/cliff/dashboard.sqlite$suffix ]]; then
        echo 'A Cliff SQLite sidecar is present. Retry after the database is quiet.' >&2
        exit 1
    fi
done
REMOTE
}

source_identity=$(remote 'bash -s' <<'REMOTE'
set -euo pipefail
printf '%s %s %s\n' "$(cat /etc/machine-id)" "$(id -u cliff)" "$(id -g cliff)"
REMOTE
)
check_source_identity "$source_identity"
[[ ${source_identity%% *} != "$(cat /etc/machine-id)" ]] || fail 'The source cannot be the storage host itself.'
if [[ -f $verification/source ]]; then
    [[ $(cat "$verification/source") == "$source_identity" ]] || fail 'This storage directory belongs to a different source.'
else
    [[ ! -e $store/data && ! -e $store/reference ]] || fail 'Use a new private migration directory for a new source.'
    printf '%s\n' "$source_identity" > "$verification/source"
fi

assert_quiet_source
if [[ -e $verification/seal.sha256 ]]; then unlink "$verification/seal.sha256"; fi
install -d -m 0700 "$store/data" "$store/reference"
reference=(/etc/systemd/system/cliff.service)
for optional in /etc/systemd/system/cliff.service.d /etc/default/cliff; do
    if remote "sudo -n test -e $optional"; then reference+=("$optional"); fi
done
reference_sources=()
for file in "${reference[@]}"; do reference_sources+=("$source_host:/.$file"); done

transfer_options+=('--rsync-path=sudo -n nice -n 10 ionice -c 3 rsync')
write_options=(--delete-delay --partial-dir=.migration-partial --bwlimit=16384 --stats)
if [[ $mode == repair ]]; then write_options+=(--checksum); fi
verify_options=(--delete --dry-run --checksum --out-format='%i')
for tree in "${migration_trees[@]}"; do
    target=$store/data$tree
    [[ $(realpath -m -- "$target") == "$target" ]] || fail 'A staging tree has a symlink in its destination path.'
    if [[ ! -d $target ]]; then install -d -m 0750 "$target"; fi
    filters=()
    if [[ $tree == "$state_root" ]]; then filters=("${state_filters[@]}"); fi
    printf 'Collecting %s\n' "$tree"
    nice -n 10 ionice -c 3 rsync "${transfer_options[@]}" "${write_options[@]}" "${filters[@]}" "$source_host:$tree/" "$target/"
done
rsync "${transfer_options[@]}" "${write_options[@]}" --relative "${reference_sources[@]}" "$store/reference/"

for tree in "${migration_trees[@]}"; do
    filters=()
    if [[ $tree == "$state_root" ]]; then filters=("${state_filters[@]}"); fi
    differences=$(nice -n 10 ionice -c 3 rsync "${transfer_options[@]}" "${verify_options[@]}" "${filters[@]}" "$source_host:$tree/" "$store/data$tree/")
    [[ -z $differences ]] || fail "Checksum or metadata differences remain in $tree. Run capture again or use repair."
    printf 'Source comparison verified %s\n' "$tree"
done
differences=$(rsync "${transfer_options[@]}" "${verify_options[@]}" --relative "${reference_sources[@]}" "$store/reference/")
[[ -z $differences ]] || fail 'The service reference differs from the source.'
assert_quiet_source
check_payload "$store/data"

hash_tree "$store/data" > "$verification/data.sha256"
hash_tree "$store/reference" > "$verification/reference.sha256"
assert_quiet_source
(
    cd -- "$verification"
    sha256sum data.sha256 reference.sha256 source > seal.sha256.pending
    mv -T -- seal.sha256.pending seal.sha256
)
sync -f "$store"
printf 'Verified migration copy saved in %s\n' "$store"
