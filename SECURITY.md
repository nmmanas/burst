# Security policy

burst creates servers in your cloud account, holds your provider tokens and an ssh key, and runs
commands as root on the servers it makes. A bug here can cost money or expose code, so reports are
welcome and handled first.

## Reporting a vulnerability
Use **GitHub's private reporting**: the repository's Security tab → *Report a vulnerability*.
Please do not open a public issue for anything exploitable. Include the burst version
(`burst --version`), the provider, and the smallest steps that show it.

You get an answer within 7 days. A fix ships as a new release with a CHANGELOG line that credits
you (unless you would rather not be named).

## Supported versions
Only the latest release gets fixes while burst is 0.x.

## In scope
- Anything that lets someone other than you reach a burst server (firewall, SSH, host keys).
- A secret leaving your machine: tokens, files matched by `SECRET_EXCLUDES`, `--secret` values
  written to disk or a process list.
- A burst server writing outside `--dir` on your machine (`--get`).
- burst deleting servers it did not create, or failing to delete its own (runaway cost).
- Supply chain: the presets (`--with`) installing something other than the pinned artifact.

## Out of scope (documented limits)
- What your own command does on the server (it runs as root, or as `burst` with `--user`).
- The provider itself: your code and the server's user data sit on the provider's disks.
- A machine where someone else can already read `~/.config/burst/env` or the state directory.

The security model is described in the README's Security section.
