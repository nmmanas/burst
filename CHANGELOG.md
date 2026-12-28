# Changelog

Versions follow [semver](https://semver.org); while burst is 0.x a minor version may change
behaviour. Each release is the git tag `v<version>`; its assets are `burst-<version>.tar.gz` (burst, cloud-init.yaml, providers/) and
`SHA256SUMS`.

## Unreleased
- `burst --help` exits 0 (it exited 2, so agents read the usage as a failed call).

## 0.1.0 (2026-12-22)
First public version. Since the private dogfood build (2026-11-30):

- **Owner label** is `m<10 hex of sha256(/etc/machine-id)>` by default (no hostname in it), so two
  machines called `ubuntu` on one account never reap each other's servers. Set `BURST_OWNER` to
  keep an older label; it is also read from the config file and written into the reaper unit.
- **Host keys pinned:** burst generates each server's ssh host key and checks it strictly from the
  first connection; a server answering with another key is refused (exit 4).
- **`--get` is safe:** relative paths only; files come back without device files, owners or
  symlinks pointing outside the fetched tree.
- **More secrets stay home:** keys, certificates, `.npmrc`/`.pypirc`/`.netrc`, cloud credentials and
  Terraform state are never uploaded; `.burstignore` adds patterns; `--include PAT` puts one back;
  a `.git/config` with a token in a remote URL is held back with a warning.
- **Monthly budget:** `BURST_MAX_MONTH_USD` (notice at 80%, no new server at 100%).
- **`burst doctor`:** read-only check of tools, tokens and scopes, firewall source, template, reaper.
- **Pinned presets:** node from NodeSource's apt repo with a fixed signing-key fingerprint, uv as a
  sha256-checked release; nothing is piped from a URL into a shell.
- `--secret NAME` and `--user`: see the README.
- **Providers are plugins:** each cloud is one file in `providers/` (contract in
  `providers/README.md`); files in `~/.config/burst/providers/` load too, so a third cloud needs no
  change to burst. Releases ship as `burst-<version>.tar.gz`.
- **`burst retire-label OLD`** removes an old label's firewall and key. Hetzner finds our ssh key by
  fingerprint, so a key registered under another label is reused.
