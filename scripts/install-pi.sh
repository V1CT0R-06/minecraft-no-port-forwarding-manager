#!/usr/bin/env bash
set -euo pipefail

if [[ $EUID != 0 || $(hostname -s) != homelab-mc || $(dpkg --print-architecture) != arm64 ]]; then
    echo 'Run with sudo on the ARM64 destination homelab-mc.' >&2
    exit 1
fi
if systemctl is-active --quiet cliff.service; then
    echo 'Cliff is running. Installation requires a stopped destination.' >&2
    exit 1
fi

script_dir=$(cd -- "$(dirname -- "$0")" && pwd)
cliff_version=0.3.3
cliff_sha256=b0dcb5ea2cfb3806e8ba8ecf050afd979e27631c1a97b71c2f7e32fbc65567e3
cliff_archive=cliff-$cliff_version-linux-arm64.zip

apt-get update
DEBIAN_FRONTEND=noninteractive apt-get install --no-install-recommends -y \
    ca-certificates curl unzip rsync python3 file sysstat \
    openjdk-21-jre-headless openjdk-25-jre-headless

if ! getent passwd cliff >/dev/null; then
    useradd --system --user-group --home-dir /var/lib/cliff --shell /usr/sbin/nologin cliff
fi
for directory in /var/lib/cliff /srv/cliff/servers; do
    if [[ ! -d $directory ]]; then
        install -d -o cliff -g cliff -m 0750 "$directory"
    fi
done
if [[ ! -d /srv/minecraft ]]; then
    install -d -m 0700 /srv/minecraft
fi
if [[ ! -d /srv/minecraft/backups ]]; then
    install -d -m 0750 /srv/minecraft/backups
fi

if [[ -x /opt/cliff/cliff && -f /opt/cliff/web/index.html ]]; then
    installed=$(/opt/cliff/cliff --version)
    if [[ $installed != "cliff $cliff_version "* ]]; then
        printf 'Existing Cliff installation needs review: %s\n' "$installed" >&2
        exit 1
    fi
elif [[ -e /opt/cliff || -L /opt/cliff ]]; then
    echo 'Review the existing /opt/cliff directory before installing.' >&2
    exit 1
else
    install -d -m 0755 /opt
    work=$(mktemp -d /opt/.cliff-install.XXXXXXXX)
    trap 'rm -rf -- "$work"' EXIT
    curl -fsSL --retry 3 "https://github.com/W1seGit/Cliff/releases/download/v$cliff_version/$cliff_archive" -o "$work/$cliff_archive"
    printf '%s  %s\n' "$cliff_sha256" "$work/$cliff_archive" | sha256sum --check
    unzip -q "$work/$cliff_archive" -d "$work"
    test -f "$work/cliff/web/index.html"
    chmod 0755 "$work/cliff/cliff"
    chmod 0755 "$work/cliff"
    mv -T -- "$work/cliff" /opt/cliff
fi

unit=/etc/systemd/system/cliff.service
if [[ -e $unit ]] && ! cmp -s "$unit" "$script_dir/../cliff.service.example"; then
    echo 'Review the existing cliff.service before replacing it.' >&2
    exit 1
fi
install -m 0644 "$script_dir/../cliff.service.example" "$unit"
systemctl daemon-reload

for major in 21 25; do
    "/usr/lib/jvm/java-$major-openjdk-arm64/bin/java" -version
done
/opt/cliff/cliff --version
printf '%s\n' 'Cliff is installed. Configure NetBird and finish the transfer before enabling it.'
