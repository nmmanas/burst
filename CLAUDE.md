# burst — router doc for agents working on this repo

Run:   `./burst` (no args: usage) · `./burst avail` · `./burst run -- nproc` (needs a token; creates a real server)
Test:  `bash test/test-burst.sh` — stubbed curl/ssh/rsync/systemctl; creates nothing, sends nothing, reads no real config
Lint:  `shellcheck -S warning burst providers/*.sh test/test-burst.sh` (CI job `shellcheck`; not installed on every box)
Release: bump `BURST_VERSION` + `CHANGELOG.md`, push tag `v<version>` → `release.yml` (tests, tag check, assets + SHA256SUMS)
CI:    `.github/workflows/test.yml` runs the tests on push and pull requests (bash only, seconds; no deploys, no artifacts)
Files: `burst` (the whole tool, bash) · `providers/*.sh` + `providers/README.md` (cloud plugins, contract) · `cloud-init.yaml` (server template, ASCII only) · `docs/agents.md`

## Shape of the code (top to bottom in `burst`)
1. Header: commands, options, every setting (environment or `$BURST_CONFIG_DIR/env`, read as KEY=value, never sourced).
2. Helpers: `log`/`die`, `notify` (BURST_NOTIFY command / BURST_WEBHOOK / log), `src_ip` (firewall source), `load_token`.
3. Providers are plugins: `providers/<p>.sh` (built in: hetzner, digitalocean) plus
   `$BURST_CONFIG_DIR/providers/*.sh`, sourced at start; the contract is `providers/README.md`. The core
   never names a cloud: it dispatches through `provider_of_type`/`provider_of_id` (prefixes: `do:`/`do-`;
   Hetzner owns bare types and numeric ids), `per_second`, `currency_of`, `provider_tokens`.
   `list_servers` merges every enabled provider's `_list` and sets `.ok.<p>`; `can_judge` honours it.
   `try_type` checks the template, makes the user data, then calls `<p>_create`.
4. Placement: `attach` (room = jobs < cores/CORES_PER_JOB and CPU < BUSY_FULL from `server_load`),
   creation under one flock in `cmd_run`, `take_hold` for prewarm holds.
5. Run: ssh wait, setup presets (once per server, flock on the server), `HARDEN_CHECK` (+`HARDEN_DIAG`
   evidence on failure), load gate, rsync up, command, rsync `--get` back, `finish` (record, samples,
   delete if idle-due).
6. Records: `running/<name>.json` while a step runs (`note_phase`: ssh, setup, queued, upload, running, fetch; removed in `finish`), samples copied every BURST_SAMPLE_EVERY s by `start_sampler`; `record_step` → `$STATE/steps.jsonl` (+ `$BURST_RECORD_DIR/burst.jsonl`), `ledger.tsv` per
   deleted server, `jobs.tsv` per step, `samples/<id>.tsv` (5 s CPU/mem from the server's sampler).
   Placement also checks `budget_gate` (BURST_MAX_MONTH_USD, `month_spend` = ledger + running) before
   creating. A create sends `make_user_data` (template + a host key made here); `pin_host` writes
   `hostkeys/<id>.pub` + `known_hosts.<id>`, and `ssh_opts` is strict for any server with a pinned key.
   Run extras: `upload_filters` (SECRET_EXCLUDES, `.burstignore`, `.git/config` token check, `--include`
   first), `--secret` (stdin → /dev/shm, prelude exports and deletes), `--user` (runuser -u burst).
   Presets: `NODE_SETUP`/`UV_SETUP` with pinned fingerprint and sha256 (bump procedure in the comment).
7. Commands: `doctor` (read-only), `retire-label OLD`, `ls`, `rm`, `reap` (idle, over-cap, unknown on the 2nd round, never with a live job),
   `warm`, `avail`, `cost`, `report`, `install-reaper`.

## Rules (each one came from a real failure)
- **A list that failed is "unknown", never "empty".** Callers honour `.ok.<provider>` (`can_judge`); nothing is deleted on one sighting.
- **cloud-init.yaml is ASCII only** — DigitalOcean's cloud-init skipped the whole file over one em dash. The tests check.
- **No firewall, no server; no hardening, no use.** Never relax either to make a test or a run pass.
- **Prices are per location** — never show or compare a type's minimum across locations.
- **Every server is billed at least its minimum** (Hetzner: one started hour; DigitalOcean: 60 s).
- **Tests isolate from the caller's environment**: the runner blanks tokens, config paths, BURST_RECORD_DIR and HOME; a new setting read from the environment gets blanked there too.
- **Don't commit anything from a real state dir or config dir** (tokens, the ssh key, ledgers).
- **Under `set -o pipefail`, never test a failing command through a pipe** (`cmd | grep -q x` is
  false when `cmd` exits non-zero, even if grep matched). Capture first: `out="$(cmd 2>&1)"; grep -q x <<<"$out"`.
  Bit twice in one day (host-key mismatch message; a usage test).
- **What comes back from a server is data**: fetch with `-rltp --safe-links`, never `-a` (a real run
  brought back a device node, a foreign uid and links to /etc/passwd with `-a`).
- **A value the user passes as a secret never appears in argv, a file on disk or a log**; send it on
  stdin. Tests grep every captured file for it.
- **Every setting the reaper needs to find the servers (`BURST_OWNER`) goes into the reaper unit**:
  a reaper under another label silently deletes nothing.
- **A comment line must not start with `# shellcheck`**: shellcheck parses it as a directive.

More checkable rules (callers and `--type`, renames, test logging): `CONVENTIONS.md`.
