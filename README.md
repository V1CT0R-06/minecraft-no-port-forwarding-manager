# Minecraft without port forwarding, managed with Cliff

This repository documents a small Minecraft homelab built around
[Cliff](https://getcliff.dev/). Cliff manages the servers, console, players,
files, backups and Playit agent from one web page.

There is no custom panel in this repository. Install Cliff from its official
release or installer. Do not copy Cliff into this repository.

## How connections work

```text
Friend's Minecraft client
  -> minecraft.example.com
  -> DNS-only CNAME and Minecraft SRV record
  -> Playit public relay
  -> Playit agent managed by Cliff
  -> local Minecraft port
  -> the active Minecraft server
```

No router port forwarding is required. Friends do not need NetBird. NetBird is
only the private route used by the administrator to open Cliff.

## Current Mangualde installation

The installed layout is:

```text
/opt/cliff/                 Cliff 0.3.3 program and web files
/var/lib/cliff/             Cliff settings, database and Playit agent
/srv/cliff/servers/Paper/   complete Paper installation and world
/srv/cliff/servers/Pixelmon complete Pixelmon installation and world
/srv/minecraft/backups/     retained gameplay recovery backups
```

Cliff runs as the unprivileged `cliff` account through `cliff.service`. The
dashboard is available privately at:

```text
http://100.96.58.169:8080
```

That address is the machine's NetBird address. It is not a public website.

### Servers

| Server | Software | Java | Memory | Local port | Whitelist |
|---|---|---:|---:|---:|---|
| Paper | Minecraft 26.2, Paper build 120 | 25 | 1–5 GiB | 25565 | disabled; five saved entries retained |
| Pixelmon | Minecraft 1.21.1, NeoForge 21.1.200, Pixelmon/TCG 9.3.16 | 21 | 1–5 GiB | 25566 | disabled; five saved entries retained |

Only one server is intended to run at a time. Cliff's dashboard blocks the
normal Start button while another server runs. Cliff 0.3.3 does not enforce
that rule against a deliberately crafted API request, so use the dashboard.

The 1 GiB minimum avoids reserving the full heap at startup. The 5 GiB maximum
leaves room on this 8 GB host for Linux, Cliff, Playit, NetBird and Java native
memory. Recheck these values after moving to different hardware.

Pixelmon's exact mod files are kept in its server folder. Do not update
Minecraft, NeoForge or either Pixelmon JAR independently.

### Public addresses

| Server | Address | Local destination | DNS SRV target |
|---|---|---|---|
| Paper | `minecraft.victormorais.fyi` | `127.0.0.1:25565` | `body-essay.gl.at.ply.gg:32915` |
| Pixelmon | `pixelmon.victormorais.fyi` | `127.0.0.1:25566` | `voice-designers.gl.at.ply.gg:32940` |

The matching host records are DNS-only CNAMEs to the assigned `joinmc.link`
names. The `_minecraft._tcp` SRV records contain the Playit host and port.
Never enable Cloudflare's orange-cloud HTTP proxy for Minecraft records.

LAN DHCP changes do not affect friends because Playit makes the outbound
connection. NetBird is independent of Playit and is only for private
administration.

## Fresh Linux installation

Use a 64-bit Linux distribution. Read the upstream installer before running
it, then install from the official source:

```bash
curl -fsSL https://getcliff.dev/install.sh -o /tmp/install-cliff.sh
less /tmp/install-cliff.sh
sh /tmp/install-cliff.sh --data-dir /var/lib/cliff --server-root /srv/cliff/servers
```

The first browser visit creates the administrator account. Use a unique long
password. Do not place that password in this repository.

For a dedicated service account and boot startup, create `cliff`, put Cliff in
`/opt/cliff`, copy `cliff.service.example` to `/etc/systemd/system/cliff.service`,
and run:

```bash
sudo systemctl daemon-reload
sudo systemctl enable --now cliff
```

The example exposes port 8080 on the host. Keep it private with LAN and
NetBird; do not publish it through Playit, Cloudflare or router forwarding.

Install NetBird using its official Linux instructions, sign the machine into
your private NetBird network, and browse to `http://NETBIRD_IP:8080`.

## Importing a server

1. Stop the old server cleanly and confirm no Java process remains.
2. Keep a separate verified backup.
3. In Cliff, choose **Import server** and select the complete server folder.
4. Confirm the detected server type, version, Java path, memory and port.
5. Compare `world`, mods, plugins, properties, whitelist and operator files.
6. Start it once, read the console, join with a real client, then stop it.
7. Remove the old runtime only after every check passes.

Import the complete folder, not only the `world` directory. Player inventory,
positions, advancements, statistics, dimensions, server configuration, mods
and plugins live in several places.

## Daily management

- Start, stop and restart servers from Cliff's Overview page.
- Stop the active server before starting the other one.
- Use Console for Minecraft commands, not Linux commands.
- Use Players for operators, bans and whitelist entries.
- Use Files carefully; download or back up a file before editing it.
- Create a Cliff backup before updates or configuration changes.
- Keep Minecraft, loaders, mods and plugins at their current versions unless
  an upgrade has been researched and backed up first.

Whitelisting is currently disabled on both servers. Their existing
`whitelist.json` entries are retained so they are available if the setting is
enabled later.

## Playit

Open **Public Access** in Cliff, install the Playit agent, and claim it with
your existing Playit account. Reuse existing tunnels when migrating:

```text
Paper:    127.0.0.1:25565
Pixelmon: 127.0.0.1:25566
```

Do not delete working tunnels before the replacement agent and a real client
connection have been tested. Keeping the same tunnel assignments preserves the
custom DNS names.

Cliff 0.3.3 manages the running Playit process, but does not automatically
start that process after the Cliff daemon itself restarts. After a host reboot,
open Public Access and press **Start agent** if it is stopped. This is an
upstream limitation; this repository does not patch Cliff or add a replacement
service.

## Backups

Backups must live outside the live server folder. A useful backup contains the
whole Paper or Pixelmon directory and must be created while the server is
stopped or through Cliff's safe backup function.

At minimum, verify:

```bash
du -sh /srv/cliff/servers/Paper /srv/cliff/servers/Pixelmon
find /srv/cliff/servers/Paper -type f | wc -l
find /srv/cliff/servers/Pixelmon -type f | wc -l
```

Test restoration periodically. A backup that has never been restored is not a
fully verified recovery plan.

## Raspberry Pi 4 8 GB migration

Use a 64-bit OS, an SSD, wired Ethernet where possible, active cooling, and a
dedicated quality 5 V / 3 A USB-C power supply. A spare USB-A port on a shared
charger is not recommended for unattended Minecraft hosting: voltage drop or
shared power limits can throttle or corrupt storage.

Recommended base choices:

- Raspberry Pi OS Lite 64-bit or Ubuntu Server ARM64;
- ARM64 Java 25 for this Paper server;
- ARM64 Java 21 for Pixelmon;
- the official Cliff Linux ARM64 release;
- the official Playit Linux ARM64 agent installed by Cliff;
- NetBird's ARM64 package;
- SSD storage rather than a microSD card for live worlds.

Cliff, Java, Playit and NetBird have ARM64 builds. Paper is Java and is expected
to run. NeoForge and the installed Pixelmon JARs are Java archives and no
architecture-specific native mod was found during this migration. Pixelmon on
a Pi 4 still requires real-device testing: CPU performance will be below the
OptiPlex, especially during generation, startup and busy modded gameplay.

Run only one Minecraft server at a time. Start with `-Xms1G -Xmx5G`; reduce the
maximum if the OS swaps or Java is killed. Do not assume that equal RAM means
equal server performance.

### Transfer procedure

1. Install the same Cliff release, Java 21 and Java 25 on the Pi.
2. Stop both servers and Cliff on the old host.
3. Copy `/var/lib/cliff` and `/srv/cliff/servers` with ownership and timestamps.
4. Copy genuine recovery backups separately if wanted.
5. Fix ownership to the Pi's `cliff` user and group.
6. Start Cliff, but leave both Minecraft servers stopped.
7. Verify versions, Java paths, ports, worlds, mods, players and settings.
8. Move or reclaim the existing Playit agent and keep the tunnel assignments.
9. Because the public Playit targets stay the same, Cloudflare DNS normally
   needs no change.
10. Start and test Paper, stop it, then start and test Pixelmon.
11. Confirm the original worlds and player inventories with a real client.

Example transfer while everything is stopped:

```bash
sudo rsync -aHAX --numeric-ids /var/lib/cliff/ pi-host:/transfer/cliff-data/
sudo rsync -aHAX --numeric-ids /srv/cliff/servers/ pi-host:/transfer/servers/
```

Do not blindly preserve numeric user IDs on the final destination. Move the
files into their final locations and assign them to the new host's `cliff`
account before starting Cliff.

## Validation checklist

- Cliff and NetBird are active after boot.
- The dashboard is reachable only through trusted LAN/NetBird routes.
- Paper reports Minecraft 26.2 and Paper build 120 on Java 25.
- Pixelmon reports Minecraft 1.21.1, NeoForge 21.1.200 and Pixelmon 9.3.16 on
  Java 21.
- Each server loads its existing `world`.
- Whitelist files contain the expected players and `white-list=false`.
- Paper uses port 25565; Pixelmon uses port 25566.
- Playit shows both existing tunnels and the correct local destinations.
- Both custom domains work from a real Minecraft client.
- Starting, console commands, player management, saving and stopping work.
- Both servers are left stopped after migration testing.

## Useful commands

```bash
sudo systemctl status cliff netbird
sudo journalctl -u cliff -n 100 --no-pager
sudo systemctl restart cliff
sudo ss -ltnp | grep -E ':8080|:25565|:25566'
```

Restarting Cliff also stops its managed Playit child. Check Public Access after
the restart and start the agent if needed.

## Updates

Read the [Cliff release notes](https://github.com/W1seGit/Cliff/releases) and
[official documentation](https://getcliff.dev/docs) before updating. Back up
`/var/lib/cliff` and both server directories first. Do not update Minecraft,
Paper, NeoForge or Pixelmon merely because Cliff itself is being updated.

## Security

- Never commit Cliff's database, Playit secret, worlds, player files or logs.
- Never expose the dashboard publicly without a properly secured design.
- Keep Minecraft authentication in online mode.
- Keep SSH key-based and restrict administrative access with NetBird.
- Use DNS-only records for Minecraft; Cloudflare's HTTP proxy is not a
  Minecraft proxy.

This repository is documentation for one deployment. Cliff itself is developed
and licensed by its upstream project.
