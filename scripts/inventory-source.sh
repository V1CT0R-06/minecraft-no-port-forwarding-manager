#!/usr/bin/env bash
set -euo pipefail

paths=(/srv/cliff/servers/Paper /srv/cliff/servers/Pixelmon /var/lib/cliff /srv/minecraft/backups)

printf 'Allocated bytes\n'
du -s -B1 --total -- "${paths[@]}"
printf '\nApparent bytes\n'
du -s -B1 --apparent-size --total -- "${paths[@]}"
printf '\nCliff state by first-level entry, allocated bytes\n'
du -a -B1 --max-depth=1 -- /var/lib/cliff | sort -n
printf '\nRecovery backups by first-level entry, allocated bytes\n'
du -a -B1 --max-depth=1 -- /srv/minecraft/backups | sort -n
printf '\nFilesystems and free space\n'
df -B1 -T -- "${paths[@]}"
printf '\nTop-level ownership and modes\n'
stat -c '%a %u:%g %n' -- "${paths[@]}" /var/lib/cliff/dashboard.sqlite /var/lib/cliff/tools/playit/playit.toml
