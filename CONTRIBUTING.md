# Contributing

Thanks for helping. burst is one bash script, a cloud-init template and a stubbed test suite.

## Before you open a pull request
1. Run the tests: `bash test/test-burst.sh`. They stub curl, ssh, rsync and systemctl, so they
   create nothing, send nothing and read none of your config. Every change comes with a test that
   fails without it.
2. Run `shellcheck -S warning burst providers/*.sh test/test-burst.sh` (CI does too).
3. If you changed how burst is run, configured or extended, update the README, `CLAUDE.md` (the map
   of the code for agents and humans) and `CHANGELOG.md` under the unreleased version.
4. Keep `cloud-init.yaml` ASCII only: DigitalOcean's cloud-init skips the whole file over one
   non-ASCII character.

A real-server check is welcome but optional: say in the PR what you ran (`burst run -- nproc` on
which provider) and what it cost.

## Adding a provider
A provider is one file, `providers/<name>.sh`, with the functions listed in
[providers/README.md](providers/README.md): create (firewall first, then the server with burst's
user data), list, delete, avail, doctor, retire-label, plus its billing unit and currency. The core
needs no change. Add stub responses and a test block for it in `test/test-burst.sh`. You can try it
first without forking: put the file in `~/.config/burst/providers/`.

## Rules that came from real failures
They are in `CLAUDE.md` under "Rules". The short version: a failed list means "unknown", never
"empty"; no firewall, no server; no hardening, no use; tests never read the caller's environment.

## Security issues
Not here: see [SECURITY.md](SECURITY.md).

By contributing you agree that your work is released under the MIT license (see LICENSE).
