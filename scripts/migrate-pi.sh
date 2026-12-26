#!/usr/bin/env bash
set -euo pipefail

usage() {
    echo 'Usage: sudo --preserve-env=SSH_AUTH_SOCK scripts/migrate-pi.sh {plan|seed|final|repair|verify} user@SOURCE' >&2
    exit 2
}

[[ $# == 2 ]] || usage
mode=$1
source_host=$2
case "$mode" in plan|seed|final|repair|verify) ;; *) usage ;; esac
[[ $source_host =~ ^[[:alnum:]_][[:alnum:]_.-]*@[[:alnum:]][[:alnum:].-]*$ ]] || usage

fail() { printf '%s\n' "$*" >&2; exit 1; }
[[ $EUID == 0 && -n ${SUDO_USER:-} && $SUDO_USER != root ]] || fail 'Run via sudo from the destination SSH account.'
[[ $(hostname -s) == homelab-minecraft && $(dpkg --print-architecture) == arm64 ]] || fail 'Run on the ARM64 destination homelab-minecraft.'
[[ -f /etc/systemd/system/cliff.service && -x /opt/cliff/cliff ]] || fail 'Install destination Cliff first.'

# Use the operator's SSH configuration, pinned known_hosts and optional forwarded agent.
transport=(runuser -u "$SUDO_USER" -- ssh -o BatchMode=yes -o StrictHostKeyChecking=yes -o ForwardAgent=no)
remote() { "${transport[@]}" "$source_host" "$@"; }

exec 9>/run/lock/cliff-pi-transfer.lock
flock -n 9 || fail 'Another migration process is already running.'
listeners=':(25565|25566)$'
assert_destination_stopped() {
    local state sockets
    state=$(systemctl show -p ActiveState --value cliff.service)
    [[ $state == inactive || $state == failed ]] || fail "Destination Cliff is $state."
    if systemctl is-enabled --quiet cliff.service; then
        fail 'Keep the destination Cliff unit disabled during migration.'
    fi
    sockets=$(ss -H -ltn | awk '{print $4}')
    if grep -Eq "$listeners" <<< "$sockets" || pgrep -u cliff -x 'java|playit|playit-cli|cliff' >/dev/null; then
        fail 'Destination Minecraft, Playit or Cliff is still running.'
    fi
}

assert_source_stopped() {
    remote bash -s <<'REMOTE'
set -euo pipefail
state=$(systemctl show -p ActiveState --value cliff.service)
case "$state" in inactive|failed) ;; *) echo "Source Cliff is $state." >&2; exit 1 ;; esac
sockets=$(ss -H -ltn | awk '{print $4}')
if grep -Eq ':(25565|25566)$' <<< "$sockets" || pgrep -x 'playit|playit-cli' >/dev/null || pgrep -u cliff -x 'java|cliff' >/dev/null; then
    echo 'Source Minecraft, Cliff or Playit is still running.' >&2
    exit 1
fi
REMOTE
}

server_root=/srv/cliff/servers
state_root=/var/lib/cliff
backup_root=/srv/minecraft/backups
marker=/var/lib/.cliff-pi-migration-source
assert_destination_stopped
source_identity=$(remote bash -s <<'REMOTE'
set -euo pipefail
printf '%s %s %s\n' "$(cat /etc/machine-id)" "$(id -u cliff)" "$(id -g cliff)"
REMOTE
)
read -r source_id source_uid source_gid <<< "$source_identity"
[[ $source_id =~ ^[a-f0-9]{32}$ && $source_uid =~ ^[0-9]+$ && $source_gid =~ ^[0-9]+$ ]] || fail 'Could not identify source machine and Cliff account.'
[[ $source_id != "$(cat /etc/machine-id)" ]] || fail 'Source and destination are the same machine.'

state_filters=(--exclude='/java/' --exclude='/tools/playit/playit' --exclude='/tools/playit/playit.download'
    --exclude='/tools/playit/agent.json' --exclude='/cliff.pid' --exclude='/cliff-state.json'
    --exclude='/cliff.token' --exclude='/restart-resume.json')

for directory in "$server_root" "$state_root" "$backup_root"; do
    [[ $(realpath -m -- "$directory") == "$directory" ]] || fail "Symlink in destination path $directory."
done
if [[ -f $marker ]]; then
    [[ $(cat "$marker") == "$source_id" ]] || fail 'The destination already contains a replica of a different source.'
else
    [[ $mode != verify ]] || fail 'Run a transfer before verification.'
    for directory in "$server_root" "$state_root" "$backup_root"; do
        if [[ -d $directory && -n $(find "$directory" -mindepth 1 -maxdepth 1 -print -quit) ]]; then
            fail "Initial destination $directory must be empty."
        fi
    done
fi

remote "sudo -n test -s $state_root/dashboard.sqlite && sudo -n test -d $server_root/Paper && sudo -n test -d $server_root/Pixelmon && sudo -n test -d $backup_root" ||
    fail 'Source paths or noninteractive source sudo are unavailable.'
if [[ $mode == final || $mode == repair || $mode == verify ]]; then
    assert_source_stopped
fi
if [[ $mode == seed || $mode == final || $mode == repair ]]; then
    (umask 077; printf '%s\n' "$source_id" > "$marker")
fi

rsync_options=(-aHAXS --modify-window=-1 --numeric-ids "--usermap=$source_uid:$(id -u cliff)" "--groupmap=$source_gid:$(id -g cliff)"
    --protect-args -e "${transport[*]}" '--rsync-path=sudo -n rsync')
case "$mode" in
    plan) rsync_options+=(--dry-run --stats) ;;
    seed) rsync_options+=(--partial-dir=.migration-partial --stats --info=progress2) ;;
    final|repair) rsync_options+=(--delete-delay --partial-dir=.migration-partial --stats --info=progress2) ;;
    verify) rsync_options+=(--delete --dry-run --checksum --out-format='%i') ;;
esac
if [[ $mode == repair ]]; then
    rsync_options+=(--checksum)
fi

sync_tree() {
    local directory=$1 differences status=0
    shift
    printf '%s %s\n' "$mode" "$directory"
    if [[ $mode == verify ]]; then
        differences=$(rsync "${rsync_options[@]}" "$@" "$source_host:$directory/" "$directory/")
        [[ -z $differences ]] || fail "Checksum or metadata differences remain in $directory. Review a private itemized dry run."
    else
        rsync "${rsync_options[@]}" "$@" "$source_host:$directory/" "$directory/" || status=$?
        if [[ $mode == seed && $status == 24 ]]; then
            echo 'Source files changed during the live seed. The offline final pass reconciles them.' >&2
        elif (( status != 0 )); then
            return "$status"
        fi
    fi
}

sync_tree "$server_root"
sync_tree "$backup_root"
if [[ $mode != seed ]]; then
    sync_tree "$state_root" "${state_filters[@]}"
fi
if [[ $mode == final || $mode == repair || $mode == verify ]]; then
    assert_source_stopped
    test "$(sqlite3 -readonly "$state_root/dashboard.sqlite" 'PRAGMA quick_check;')" = ok
    test -s "$state_root/tools/playit/playit.toml"
    [[ $(stat -c '%a' "$state_root/tools/playit/playit.toml") == 600 ]] ||
        fail 'Review the destination Playit credential permissions before starting Cliff.'
fi
