#!/usr/bin/env bash

server_root=/srv/cliff/servers
state_root=/var/lib/cliff
backup_root=/srv/minecraft/backups
# shellcheck disable=SC2034  # Used by capture and restore.
migration_trees=("$server_root" "$backup_root" "$state_root")
# shellcheck disable=SC2034  # Used by capture.
state_filters=(--exclude='/java/' --exclude='/tools/playit/playit' --exclude='/tools/playit/playit.download'
    --exclude='/tools/playit/agent.json' --exclude='/cliff.pid' --exclude='/cliff-state.json'
    --exclude='/cliff.token' --exclude='/restart-resume.json' --exclude='/dashboard.sqlite-journal'
    --exclude='/dashboard.sqlite-wal' --exclude='/dashboard.sqlite-shm')

fail() { printf '%s\n' "$*" >&2; exit 1; }

setup_transport() {
    local host=$1
    [[ $EUID == 0 && -n ${SUDO_USER:-} && $SUDO_USER != root ]] || fail 'Run via sudo from the SSH operator account.'
    [[ $host =~ ^[[:alnum:]_][[:alnum:]_.-]*@[[:alnum:]][[:alnum:].-]*$ ]] || fail 'Use an SSH host in user@host form.'
    transport=(runuser -u "$SUDO_USER" -- ssh -o BatchMode=yes -o StrictHostKeyChecking=yes -o ForwardAgent=no -o ConnectTimeout=15)
    # shellcheck disable=SC2034  # Used by capture and restore.
    transfer_options=(-aHAXS --numeric-ids --modify-window=-1 --protect-args -e "${transport[*]}")
}

check_store_path() {
    [[ $1 =~ ^/[[:alnum:]_./-]+/migration-data$ ]] || fail 'Use an absolute path ending in /migration-data, without spaces.'
}

check_source_identity() {
    [[ $1 =~ ^[a-f0-9]{32}\ [0-9]+\ [0-9]+$ ]] || fail 'Invalid source machine and Cliff identity record.'
}

check_payload() {
    local prefix=$1
    [[ -s $prefix$server_root/Paper/world/level.dat &&
        -s $prefix$server_root/Pixelmon/world/level.dat &&
        -s $prefix$state_root/tools/playit/playit.toml ]] || fail 'Saved world metadata or Playit identity is missing.'
    [[ $(stat -c '%a' "$prefix$state_root/tools/playit/playit.toml") == 600 ]] || fail 'Playit credentials must have mode 0600.'
    python3 - "$prefix$state_root/dashboard.sqlite" <<'PY'
import pathlib
import sqlite3
import sys

path = pathlib.Path(sys.argv[1])
for suffix in ("-journal", "-wal", "-shm"):
    if pathlib.Path(f"{path}{suffix}").exists():
        sys.exit("SQLite sidecar found. Wait for a clean database before migrating.")
with sqlite3.connect(f"file:{path.as_posix()}?mode=ro", uri=True, timeout=5) as database:
    if database.execute("PRAGMA journal_mode").fetchone() != ("delete",):
        sys.exit("Unexpected Cliff SQLite journal mode.")
    if database.execute("PRAGMA quick_check").fetchall() != [("ok",)]:
        sys.exit("Cliff SQLite failed its integrity check.")
    rows = database.execute("SELECT name, path FROM servers ORDER BY name").fetchall()
    if rows != [("Paper", "/srv/cliff/servers/Paper"), ("Pixelmon", "/srv/cliff/servers/Pixelmon")]:
        sys.exit("Expected Cliff server registry entries are missing or point elsewhere.")
    if not database.execute("SELECT count(*) FROM users").fetchone()[0]:
        sys.exit("Cliff administrator account is missing.")
PY
}

hash_tree() (
    cd -- "$1" || exit
    LC_ALL=C find . -type f -print0 | LC_ALL=C sort -z | xargs -0r sha256sum
)

check_manifest() (
    cd -- "$1" || exit
    sha256sum --check --quiet --strict "$2" >/dev/null 2>&1 || fail 'A migration checksum check failed. Inspect the private manifest on the storage host.'
)
