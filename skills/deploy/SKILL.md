---
name: deploy
description: Use when you deploy, ship, restart or recreate a live or remote service (an SSH host, a docker compose stack, a systemd unit), or change its configuration. It confirms that the live state agrees with the source, not only the exit code.
---

# Deploy

A deploy is done only when the live state agrees with the source. A process that started before a fix keeps the old configuration.

## The sequence

1. **Before a change, compare the live state with the source:** bound ports and addresses, exposure env values, and the image digest.
   - Docker: compare `docker inspect <container> --format '{{json .NetworkSettings.Ports}}'` and `--format '{{.Created}}'` with the compose file.
   - systemd: compare `systemctl show <unit> --property=FragmentPath,ActiveEnterTimestamp,ExecMainStartTimestamp` with the source unit file.
2. **State the live value, the source value and the change.** Get each go.
3. **Verify from outside the service:** read the bind address (`ss -tlnp`) at the OS level. Docker NAT goes around the host firewall.
4. **A sensitive service** (a database, an admin panel, an internal API) binds to an internal address, unless it is intentionally public. An unauthenticated request to it must fail.
5. **Examine the security state.** Each exposed listener has TLS with no plaintext fallback (`openssl s_client -connect <host>:<port> -brief </dev/null`). Each container runs as a non-root user on the pinned digest (`docker inspect --format '{{.Config.User}}'`; empty means root). The live env and the rendered configuration hold no plaintext secret. The volumes stay after a recreate.
6. **Confirm that the dependent services connected again.** Report what you verified, not what you ran.

## Gos

In addition to the go list, get the user's go for these items:

- a state change on a host that an outside party operates;
- an irreversible send to an external sink on a real-value network;
- the first public network exposure of a service;
- a destructive operation on real data.

## Rules

- Read the compose files, variables, volumes and database names from the live system.
- A service that follows a network moves only to the newest version that the network runs. Apply your hardening again in each vendor file that the upgrade replaces.
- If a deploy writes a real-value credential into a container env, a unit file or a rendered configuration, examine that surface with a repo-tracked verifier that prints only `SCRUBBED`, `PRESENT` or `UNKNOWN`.
- Promote to production only after the full check suite passes.
- Before a destructive operation on real data, confirm a fresh restorable backup and dry-run the statement. A merged migration is not a go for it.
- Before you create a billed resource, look for an existing one. Record its rate, renewal date and teardown, and remove each probe resource at the end.
