---
name: remote-host-change
description: Use before you change a remote host that you reach only over the network: packages, sshd, systemd units, the firewall, the network, WireGuard, the kernel or a reboot. It prevents a lockout and gives the rollback.
---

# Change a remote host without a lockout

A real-value host needs the user's go for each item before any step here.

## Before you change an access path

1. **Read the mode of this host:** `systemctl is-enabled ssh.service ssh.socket`, `systemctl is-active ssh.service ssh.socket`, `ss -ltnp | grep ':22 '` (a `systemd` fd shows socket activation), `systemctl cat ssh.socket ssh.service`, `sshd -t`.
2. **Compare it with the host where the recipe was proved.** Stop and report each difference.
3. **Read what the package does to the units.** Search the maintainer scripts (`dpkg-deb -e`) for `daemon-reload`, `deb-systemd-invoke` and `update-state`, and compare its unit files (`dpkg-deb -x`) with `systemctl cat`.
   - Never install over a live `ssh.socket`. First move the host to a standalone `ssh.service`, as a separate change with its own dead-man.
   - Never stop the only listener before the new one is valid. Restart `sshd` only after `sshd -t` passes with the new binary.
   - Run each restart that a `policy-rc.d` blocked, and remove the `policy-rc.d` before you give back the host.
4. **Your restore removes each config directive that the old version does not know.**

## Dead-man restore

- **Back up whole trees:** `/etc/ssh`, the unit files and enablement symlinks, the binaries and `/usr/lib/openssh`, `authorized_keys`, the dpkg selections and holds, and the recorded mode.
- **Arm a timed restore before the change,** under a new unit name: `systemd-run --unit=<name>-deadman-<UTC> --on-active=10min <restore script>`. Confirm it with `systemctl list-timers`. Make the window twice the change's duration. A transient timer stops at a reboot: for a reboot, use a guard that stays, or `netplan try`.
- **The restore is exact and never ends with no listener:**
  1. Stop the units. `mv` each live ssh tree (`/etc/ssh`, `/usr/lib/openssh`, the `ssh.service.d` and `ssh.socket.d` drop-ins) into the backup directory, then `cp -a` the backup into place. Never move `/etc/systemd/system`.
  2. Put back `/usr/sbin/sshd` and each ssh unit file with `cp -a --remove-destination`.
  3. Run `systemctl daemon-reload`, set the recorded mode, run `install -d -m 0755 /run/sshd` and `sshd -t`, then start it.
  4. If nothing listens on :22, start `/usr/sbin/sshd -D -f <backup>/sshd_config.min` with `systemd-run`. Write that minimal configuration (port 22, one host key, root by key only) with the backup.
- **Prove the restore red, then green, on a scratch host** with the target's mode and old version. Make the change and break it, then confirm that a fresh login fails. Let the timer restore, then confirm that a fresh login passes and the trees are hash-equal to the backup.
- Keep the old session open. Cancel the timer only after a fresh login from a second host passes: `ssh -o ControlMaster=no -o ControlPath=none -o BatchMode=yes -o ConnectTimeout=10 …`.

## One host at a time

- Read back each host: a fresh login from two sources, the intended mode, the holds, an empty `dpkg --audit`, no `policy-rc.d` and no dead-man timer. Record the receipt before you book the next host.
- After a restore, dpkg still lists the new packages. Keep the holds, run no apt, and report `dpkg -l 'openssh*'` and `dpkg --audit`.

## If you lose access

Stop, and try on no other host. Post an `INCIDENT:` with the last good state, the backup path, the last command and the console commands that restore access, and send your orchestrator `BLOCKED`. Keep the booking: only the user can reach the host through the provider console.
