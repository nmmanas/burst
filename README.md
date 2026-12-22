# burst

**Run your coding agent's heavy steps on throwaway servers in your own Hetzner or DigitalOcean
account. Warm servers are shared, idle ones are deleted, and every step's cost is recorded.**

```
burst run --dir . --with node --get dist -- 'npm ci && npm run build'
```

You run Claude Code, Codex or your own scripts on a small VPS or laptop. A build or a test suite
pins both cores for minutes and everything else on the box stalls. burst sends that one step to an
8-vCPU server it creates in **your** cloud account, copies the result back, and deletes the server
when it is idle. You pay the provider directly, per second on DigitalOcean (about $0.14/h for 8
vCPU at the time of writing), per hour on Hetzner.

Linux only for now (bash, flock, setsid, /proc). MIT licensed.

## What it does
- **Places a step** on a warm server that has room (fewer jobs than cores/2 and under 80% CPU),
  else creates one, up to 5 servers. Two steps started at once never create two servers.
- **Deletes what is idle:** a DigitalOcean droplet as soon as no step runs on it; a Hetzner server
  near the end of the hour you already paid for. A reaper (every 5 min) catches anything left.
- **Picks the cheapest place:** your type order (DigitalOcean 8 vCPU first by default), then the
  cheapest location with stock, with price caps (€0.40/h, $0.60/h).
- **Keeps secrets home:** uploads skip `node_modules/`, `.venv/` and secrets: `.env*`, keys and
  certificates, `.npmrc`/`.pypirc`/`.netrc`, cloud credentials, `*.tfstate` (the full list is
  `SECRET_EXCLUDES` in the script), plus anything in a `.burstignore`. Tokens never leave your machine.
- **Locks the servers down:** see Security below.
- **Records everything:** each step's provider, size, region, seconds, cost, exit code, why it was
  placed there, your machine's CPU at that moment, and the server's CPU during the step.
  `burst report` prints the month; `burst cost` the bill.

## Install
```
git clone --branch v0.1.0 --depth 1 https://github.com/nmmanas/burst ~/burst
mkdir -p ~/.local/bin && ln -s ~/burst/burst ~/.local/bin/burst
mkdir -p ~/.config/burst && install -m 600 /dev/null ~/.config/burst/env
```
That pins a release (see [CHANGELOG.md](CHANGELOG.md); upgrade with `git -C ~/burst fetch --tags`
and `git -C ~/burst checkout v<new>`). Each release also carries `burst`, `cloud-init.yaml` and
`SHA256SUMS` as assets: `burst-<version>.tar.gz` holds burst, `cloud-init.yaml` and `providers/`;
check it with `sha256sum -c SHA256SUMS` and unpack it anywhere.
`burst --version` says which one you run.

Put one or both tokens in `~/.config/burst/env` (KEY=value lines; the file is read, never run):
```
DO_TOKEN=dop_v1_...
HCLOUD_TOKEN=...
```
- **DigitalOcean:** API → Tokens → custom scopes: droplet, ssh_key, sizes, tag, firewall
  (create/read/update/delete as offered) and account:read. Nothing else: such a token cannot
  touch your databases, DNS, Spaces or apps.
- **Hetzner Cloud:** create a **new project just for burst** (Console → + New project), then in it
  Security → API tokens → Read & Write. Hetzner tokens cannot be narrowed to some resources, but
  they only reach their own project: a burst-only project means a bug or a leaked token can never
  touch your other servers, volumes or firewalls.

Optional: a monthly budget, `BURST_MAX_MONTH_USD=20` in the same file (see Costs).

Needs `curl`, `jq`, `rsync`, `ssh`, `flock`. Then start the reaper, so nothing is left running:
```
burst install-reaper
```
(a systemd user timer; on a server without a login session also run `loginctl enable-linger $USER`;
without systemd it prints a cron line).

## Quick start
```
burst avail                                   # what has stock, at what price
burst run -- nproc                            # a server, 8 cores, deleted when idle
burst run --dir . --with node -- 'npm ci && npm test'
burst run --dir . --with node --get dist -- 'npm ci && npm run build'   # dist/ comes back
burst prewarm --with node --hold 15           # ready a server for a step coming later
burst ls                                      # what is running
burst report                                  # this month's steps, reasons, CPU, cost
burst doctor                                  # check the setup (read-only); run it first
NPM_TOKEN=... burst run --secret NPM_TOKEN --dir . -- 'npm publish'   # a secret, never on disk
burst run --user --dir . -- 'npm test'        # the command as an unprivileged user, not root
```
Presets for `--with`: `node` (Node 24 from NodeSource's apt repo, signing key pinned by
fingerprint), `uv` (a fixed release, sha256 checked), `ffmpeg`, `build` (build-essential), all
installed once per server; nothing is piped from a URL into a shell. Exit codes: the
command's own; 2 for a burst error (no token, no capacity, refused); 4 for a server that failed its
hardening check; 75 for `--warm-only` with no warm server that has room.

## With a coding agent
Tell the agent when to use it. A drop-in paragraph for `CLAUDE.md` / `AGENTS.md` and a
per-job cost footer recipe are in [docs/agents.md](docs/agents.md).

## Security
- **Firewall first:** before creating a server, burst makes sure a provider firewall exists that
  lets in SSH **from your public IPv4 only** and drops everything else; outbound stays open for
  npm/pip. No firewall (missing scope, no public IP), no server. If your IP changes, the rule is
  updated on the next run.
- **Hardened at boot** by [cloud-init.yaml](cloud-init.yaml): key-only root SSH, no password login,
  no forwarding, 3 login attempts, background apt off, only sshd listening. burst checks this
  (`sshd -T` and a marker) before using a server, and refuses one that fails.
- **A key of its own:** burst generates an ed25519 key used for nothing else.
- **Host keys pinned:** burst makes each server's ssh host key itself and sends it in the
  server's user data; the first connection already checks it (`StrictHostKeyChecking=yes`), so
  nobody in the middle can pose as a fresh server. A server answering with another key is refused
  (exit 4). The private half sits in the provider's user data for that server's life, which the
  provider could read anyway.
- **One label per machine, naming nothing:** servers, the firewall and the key carry
  `burst-m<10 hex of sha256(/etc/machine-id)>`: unique per machine (two machines called `ubuntu` on
  one account never reap each other's servers), and no hostname reaches the provider. Set
  `BURST_OWNER` to choose one; after changing it, `burst retire-label <old>` removes the old label's
  firewall and key once no server carries it.
- **No secrets uploaded** (see above), no tokens on the servers, and the servers know nothing about
  your machine beyond the files you send. A `.git/config` whose remote URL holds a token is held
  back with a warning. `--include PAT` uploads one file a secret pattern would skip, for one run
  (e.g. `--include .npmrc` for a registry setting a build needs).
- **What comes back is data:** `--get` takes relative paths only (no `/`, no `..`), and fetches
  files, directories and links inside the fetched tree. Device files, the server's file owners and
  symlinks pointing outside are dropped, so a compromised server cannot write past `--dir`.
- **Deletion is careful:** a server whose provider list failed is kept (a failed list means
  unknown, not gone); a labelled server burst has no record of is deleted only on its second
  unknown round, and never while a local step still uses it.

- **Secrets when you need one:** `--secret NAME` passes the environment variable NAME to the command.
  The value travels over ssh's stdin into a RAM-only file (`/dev/shm`, mode 600) that is read and
  deleted just before the command starts: it is never on a command line, in an upload, a log or a
  disk. burst refuses to pass its own tokens.
- **Not root, if you like:** `--user` runs the command as an unprivileged user `burst` without sudo,
  so it cannot read root's files, the host key or another job's secret.

What it does not protect: whatever your command does on the server (as root unless `--user`),
values you pass with `--secret` once your command has them, and the code you upload (it sits on the
provider's disk until the server is deleted). Report security problems privately: [SECURITY.md](SECURITY.md).

## Costs
You pay your provider. A month of offloading the builds and test suites of a small team-of-one
agent box came to about **$3–4** in our use (DigitalOcean 8 vCPU, per second). `burst cost` shows
the real number; `BURST_MAX_EUR_H`, `BURST_MAX_USD_H` and `BURST_MAX_SERVERS` cap it.

**Monthly budget:** `BURST_MAX_MONTH_USD=20` counts this month's deleted servers plus what running
ones have cost so far (euros at `BURST_EUR_USD`, 1.10). At 80% burst notifies once; at 100% it
creates no new server and exits 2, while steps can still join a server that is already up.
`burst cost` shows the budget line.

## Configuration
All settings are environment variables (or the same names in `~/.config/burst/env`); the full list
is at the top of the [`burst`](burst) script. The common ones: `BURST_TYPES` (type order), `BURST_MAX_MONTH_USD` (budget), `BURST_OWNER` (label),
`BURST_NOTIFY` (a command run on reaped or undeletable servers) or `BURST_WEBHOOK` (a URL that gets
a JSON POST), `BURST_RECORD_DIR` (also write each step's record there), `BURST_STATE_DIR`.

## Tests and contributing
See [CONTRIBUTING.md](CONTRIBUTING.md).
```
bash test/test-burst.sh
```
Stubbed `curl`, `ssh` and `rsync`: creates nothing, sends nothing, reads none of your config.

## Status
v0, used daily on one box since 2026-11-30. Issues and pull requests welcome.

## More clouds
Hetzner and DigitalOcean are built in. Each provider is one file under `providers/`, and burst also
loads `~/.config/burst/providers/*.sh`, so a third cloud (Vultr, Linode, Scaleway, ...) needs no change
to burst itself: [providers/README.md](providers/README.md) has the contract. Server types name their
provider with a prefix (`do:s-8vcpu-16gb`; Hetzner's have none), and `BURST_TYPES` mixes them in
the order you want them tried.
