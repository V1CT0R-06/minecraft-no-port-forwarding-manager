# Migrate Cliff to a Raspberry Pi 4

## Headless first boot

In Raspberry Pi Imager, choose **Raspberry Pi 4 → Raspberry Pi OS Lite (64-bit)**
from the current Debian Trixie release.
Flash the boot disk, preferably a USB 3 SSD, and set hostname `homelab-mc`,
Wi-Fi SSID, Wi-Fi password and country. Create the administration user, enable
SSH with public-key authentication and paste the administration machine's
migration public key. Set the locale and time zone in Imager. Connect the SSD,
active cooling and a dedicated Pi 4 USB-C supply rated for 5 V / 3 A. A freshly
connected SSD may require USB boot to be enabled in the Pi 4 bootloader. If it
fails to boot, use a temporary Raspberry Pi OS microSD to check the bootloader
and set USB boot order. [Imager](https://www.raspberrypi.com/documentation/computers/imager.html)
[Pi 4 specifications](https://www.raspberrypi.com/products/raspberry-pi-4-model-b/specifications/)

Start with SSH to `homelab-mc.local` or its DHCP address from a machine
that can reach the new Pi's LAN. Verify its ED25519 SSH fingerprint from the
local console if needed. If the administration machine is on a different LAN,
a reachable jump host on the Pi's LAN or a one-time local bootstrap is needed
until NetBird is enrolled.

## Prepare the destination

On the Pi, obtain this repository and run `sudo scripts/install-pi.sh`. It
requires the pinned hostname and ARM64, installs Debian's two headless ARM64
runtimes and diagnostics, and verifies the official Cliff 0.3.3 archive against
its published SHA-256. It installs the existing systemd unit template without
starting the daemon. The executable and web assets live in `/opt/cliff`.
[Cliff 0.3.3](https://github.com/W1seGit/Cliff/releases/tag/v0.3.3)
[Temurin 21](https://github.com/adoptium/temurin21-binaries/releases/latest)
[Temurin 25](https://github.com/adoptium/temurin25-binaries/releases/latest)

Check that these paths print the expected major versions on the Pi.

```text
/usr/lib/jvm/java-25-openjdk-arm64/bin/java   Paper
/usr/lib/jvm/java-21-openjdk-arm64/bin/java   Pixelmon
```

Install the NetBird CLI from its official Debian repository. Enroll the Pi as a
new persistent peer in the administrative group using the browser login or a
short-lived one-time setup key. If using a key, put it in a temporary 0600 file
and use `sudo netbird up --setup-key-file PATH`, then remove the file. Verify
SSH over NetBird before closing the original LAN SSH connection. Confirm the
Pi can reach the migration storage host on TCP 22. After Cliff is running,
verify that the administration Pi and Homepage host can reach the new peer
on TCP 8080. [NetBird Linux installation](https://docs.netbird.io/get-started/install/linux)
[NetBird setup keys](https://docs.netbird.io/manage/peers/bootstrap-via-config-file)

Leave Cliff stopped and disabled through transfer and checksum verification.
The unit binds to loopback by default. After verification, set
`CLIFF_HOST=NEW_NETBIRD_IP` in `/etc/default/cliff` and run
`sudo systemctl enable --now cliff.service`. It
retries binding if NetBird has not yet brought the address up at boot. Keep a
loopback binding with SSH local port forwarding if direct dashboard access is
unnecessary. Leave Playit as the only public route for Minecraft.

## Read-only inventory and sizing

From the administration machine, run the inventory on the source by piping in
the script. Run the native audit in place on the source as well. Include the
installed mod directory, its NeoForge runtime libraries, and Paper plugins if
present. The audit opens JARs, including nested JARs, and reports native
payloads with their ELF architecture where possible. A multi-platform JAR may
carry both x86-64 and AArch64. Files downloaded or extracted at runtime and
native code hidden in application resources still require a real Pi test.
The audited Pixelmon 9.3.16 universal JAR includes both Pixelmon and TCG,
AArch64 Assimp and Draco libraries, and an x86-64 Linux Discord SDK referenced
by its client rich-presence class. The installed NeoForge libraries include
AArch64 Netty epoll, JNA and LZ4. Preserve the exact JARs and check the Pi
console for native linkage errors on first start.

```bash
ssh SOURCE 'sudo -n nice -n 10 ionice -c 3 bash -s' < scripts/inventory-source.sh
ssh SOURCE 'sudo -n nice -n 10 ionice -c 3 python3 - /srv/cliff/servers/Pixelmon/mods /srv/cliff/servers/Pixelmon/libraries' \
  < scripts/audit-native.py
```

Review allocated and apparent bytes, disk and inode headroom, external mounts,
symlink targets, and owners or ACLs beyond the `cliff` account. Identify the
retained recovery backups. Keep their contents and timestamps and confirm
backup registration paths under Cliff still resolve. Use the same absolute
server and data paths on the Pi. Allow room for the OS, ARM64 runtimes, the
largest replaced file during rsync, continued world growth and at least one
future recovery backup. `df -hT` and `df -i` on the mounted destination give
the usable capacity after formatting. Do transfer planning over NetBird once
the new hardware is available.

## Capture before the original host goes offline

Choose a reachable storage host with space for one copy, room for the largest
incomplete transfer, and free space for its existing services. Keep the copy
outside the repository in a directory ending in `migration-data`. The root
of the copy has mode 0700 and retains original numeric UID/GID, file modes,
timestamps, links, ACLs and extended attributes. Its `data` directory mirrors
these absolute paths.

| Path | Contents |
|---|---|
| `/srv/cliff/servers/Paper` | Complete Paper installation, world and player state |
| `/srv/cliff/servers/Pixelmon` | Complete Pixelmon installation, world, TCG and Pokémon state |
| `/var/lib/cliff` | Server registry, administrator authentication, settings and the managed Playit identity |
| `/srv/minecraft/backups` | Existing recovery archives and their companion files |

`reference` keeps the source `cliff.service` and any local drop-ins or
`/etc/default/cliff` as reference. The Pi uses the repository's ARM64 unit
and its own NetBird identity. Keep the two server directories and Cliff state
owned by `cliff:cliff`, the database mode 0640 and `playit.toml` mode 0600. The capture excludes the source's managed Java
cache, Playit executable and installation metadata, and run-only Cliff files.
The script checks for and rejects a SQLite journal or WAL sidecar and validates
the copied database. Keep `data`, `reference`, and `verification` together and
private. `verification` contains file checksums and the source account mapping.

On the storage host, pin the verified source host key. Use a source account
with noninteractive `sudo` for `rsync` and the read-only filesystem checks.
Stop both Minecraft servers using Cliff and wait for saves to finish. Cliff
and Playit can remain active on the original machine while the games are
stopped and the SQLite database is stable. Avoid changing Cliff settings
during capture. With a temporary SSH agent holding only the migration key,
preserve `SSH_AUTH_SOCK` through sudo if needed.

```bash
sudo --preserve-env=SSH_AUTH_SOCK scripts/capture-migration.sh capture USER@SOURCE /path/to/migration-data
sudo scripts/capture-migration.sh verify /path/to/migration-data
```

The capture uses resumable rsync and compares the stored directories,
contents and metadata to the source with a checksum dry run. The separate
`verify` command checks the sealed SHA-256 manifests, saved world files,
SQLite registry and credential mode using the stored copy alone. After any
further gameplay, save and stop the server, repeat `capture`, and repeat
`verify` before powering off the original host. Rerun `capture` after an
interruption. Use `repair` for a checksum-based transfer if the comparison
finds differences with unchanged file sizes and timestamps. The mirror can
remove deleted paths from its private replica. The source stays read-only.

Once verification passes and the source has received no further changes,
the original host can be unplugged. The new Pi will need to reach only the
storage host and upstream providers. Retaining the old disk intact preserves
an independent recovery option.

## Restore from the private copy

On the new Pi, use the same `install-pi.sh` setup above and keep `cliff.service`
stopped and disabled. Mount the SSD at its final location before transferring.
Allow space for the full copy, a partial transfer and future backups. Pin the
storage host's SSH key and use a temporary key or a scoped forwarded agent.
The operator on the storage host needs noninteractive `sudo` to read the
root-owned copy. Revoke temporary SSH access after restoration.

```bash
sudo --preserve-env=SSH_AUTH_SOCK scripts/migrate-pi.sh USER@STORAGE /path/to/migration-data
```

The restore pulls directly into the installed paths and maps only the
original `cliff` UID/GID to the new account. Other ownership stays numeric.
Review any named ACL entries against the Pi's accounts. The installer creates
a root-only `/srv/minecraft` parent to protect archived player and settings
data while rsync keeps the original modes inside it. The restore checks the
manifest, compares the restored directory metadata and keeps the services
stopped if a check fails. Rerun it with the same store to resume a transfer.

## Restore Cliff and Playit

1. Start Cliff on the Pi after the offline checks. Log in using the existing
   administrator account. Confirm Paper and Pixelmon are both stopped. Review
   the two server paths and saved settings. Set the Java executable for each
   server explicitly to the matching ARM64 path above, then verify Cliff's
   launch command retains the original arguments and the 1024–5120 MiB heap.
2. In **Public Access**, choose **Install Playit agent**. Cliff installs
   `playit-linux-aarch64` for Playit 0.17.1. The copied
   `/var/lib/cliff/tools/playit/playit.toml` identifies the existing agent.
   Keep it mode 0600 and within Cliff's private data directory. Before
   starting the agent, confirm the original host is powered down or its agent
   is stopped. Keep database
   contents and credentials out of output, Git, and shared transfer paths.
   [Playit 0.17.1](https://github.com/playit-cloud/playit-agent/releases/tag/v0.17.1)
3. Press **Start agent**. Confirm that both existing tunnel assignments still
   point to `127.0.0.1:25565` and `127.0.0.1:25566`. Keep the existing DNS-only
   CNAME and SRV records. If Playit cannot reuse the credential, use their
   account's tunnel transfer flow to attach the existing tunnels to the Pi's
   agent, checking that the public relay addresses and ports stay the same.
   [Cliff Public Access](https://getcliff.dev/docs/public-access)
   [Playit support](https://discuss.playit.gg/t/playit-gg-tunnel-connection-issue/5457)
4. Test restart behavior on the Pi with both Minecraft servers stopped.
   Cliff v0.3.3 initializes the managed Playit process in a stopped state
   and documents *Start agent* in the dashboard. Use that action after a Pi
   reboot or Cliff restart until upstream provides integrated startup.
   [Cliff v0.3.3 startup implementation](https://github.com/W1seGit/Cliff/blob/v0.3.3/daemon/internal/httpserver/server.go)

## Acceptance on the Pi

Keep Raspberry Pi defaults for CPU frequency, voltage and JVM garbage
collection initially. Keep each server's `-Xms1G -Xmx5G` and current
view-distance and simulation-distance. Check swap with `swapon --show`. The current Pi has the Raspberry Pi OS
default 2 GiB zram swap. Measure Wi-Fi loss and run `vcgencmd get_throttled`
under load. With a shared USB charger, check the 5 V output rating of both
ports while both devices are connected.
Measure active swap use under load with `vmstat`. Sustained swap-in or
swap-out, memory pressure or any OOM event warrants investigation before
calling the Pi ready. Leave ample RAM for Java native memory, Linux page
cache, Cliff, Playit and NetBird. On the current microSD deployment, use `df -hT`, kernel I/O errors and
`iostat -dx mmcblk0 2 4` during a real copy or server start. MicroSD offers
no standard SMART report. For an SSD, install `smartmontools` separately if
needed and read its SMART data with `smartctl -a DEVICE`. [Raspberry Pi thermal controls](https://www.raspberrypi.com/documentation/computers/config_txt.html)
[Raspberry Pi firmware diagnostics](https://www.raspberrypi.com/documentation/computers/os.html)

- Take an idle baseline and run `sudo scripts/pi-health.sh` during cold start,
  after world load, and during representative gameplay. Expect no fresh
  undervoltage, throttling, USB resets or disk errors. `get_throttled=0x0`
  indicates none of the reported conditions has occurred since boot. Track
  temperatures under sustained load and compare the baseline and loaded
  results.
- Start **Paper alone**. Confirm Minecraft 26.2, Paper build 120 and Java 25.
  Join from outside NetBird using its public domain. Test familiar areas,
  plugins, inventories, permissions and a save/restart, then stop Paper.
- Start **Pixelmon alone**. Confirm Minecraft 1.21.1, NeoForge 21.1.200,
  Pixelmon and TCG 9.3.16, and Java 21. Join with the matching client over
  its public domain. Check an existing player's position, inventory, Pokémon
  data, dimensions and permissions, then save and stop cleanly.
- Compare idle and load CPU, RSS, page pressure, disk latency and Wi-Fi loss
  with the Dell baseline. Record start times, console errors, lag spikes, TPS
  and MSPT. Paper bundles spark. Use `spark tps` there and use any existing
  profiling command or NeoForge tick diagnostics on Pixelmon. Compare known
  chunks with new chunk generation and watch for sustained ticks above 50 ms.
  Keep any test-generated world changes in mind if rolling back.
  [Paper profiling](https://docs.papermc.io/paper/profiling/)
- Reboot the Pi with both game servers stopped. Verify NetBird and Cliff,
  restore the Playit connection from Cliff, recheck both tunnel assignments,
  and leave both game servers stopped after acceptance. The root-owned
  `/var/lib/.cliff-pi-migration-source` marker can then be removed from the Pi
  to prevent another transfer over its populated trees.

After acceptance, update the existing **Cliff** entry in Homepage's
`services.yaml`. Set both `href` and `siteMonitor` to the new NetBird IP on
port 8080. Verify the Homepage host can reach the address and check the card
in the browser. Check other monitoring configurations for the old address,
then update any Minecraft dashboard checks. Preserve the sealed copy during
acceptance. If testing fails, it remains the offline recovery baseline. If
players have saved new progress on the Pi, preserve those changes before
restoring from an older copy.
[Homepage services configuration](https://gethomepage.dev/configs/services/)
