#!/usr/bin/env bash
set -euo pipefail

if [[ $(hostname -s) != homelab-minecraft || $EUID != 0 ]]; then
    echo 'Run with sudo on homelab-minecraft.' >&2
    exit 1
fi

printf '\nFirmware and cooling\n'
vcgencmd get_throttled
vcgencmd measure_temp
vcgencmd measure_clock arm
printf '\nMemory, swap and pressure\n'
free -h
swapon --show
if [[ -r /proc/pressure/cpu && -r /proc/pressure/memory && -r /proc/pressure/io ]]; then
    cat /proc/pressure/{cpu,memory,io}
else
    echo 'Kernel pressure statistics are unavailable. Review vmstat and the kernel log below.'
fi
printf '\nFilesystem and devices\n'
df -hT / /var/lib/cliff /srv/cliff/servers
lsblk -o NAME,TYPE,SIZE,FSTYPE,TRAN,ROTA,MOUNTPOINTS
printf '\nRecent kernel power, storage and OOM messages\n'
journalctl -k -b --no-pager -g 'under.?voltage|throttl|I/O error|reset.*USB|EXT4-fs error|out of memory|oomkill|oom-kill' -n 30 || true
printf '\nMinecraft CPU, RSS and I/O activity\n'
if java_pids=$(pgrep -d, -u cliff -x java); then
    pidstat -rud -p "$java_pids" 2 3
else
    echo 'No Minecraft JVM is running as cliff.'
fi
vmstat 1 4
