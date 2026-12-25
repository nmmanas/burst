# Conventions

Checkable rules for changes to burst and for scripts that call it; reviewers can cite them by number.
The rules about the tool's own behaviour (lists, hardening, secrets) are in `CLAUDE.md` under "Rules".

1. **Never hardcode `--type` in a script, prompt or integration that calls `burst run`.** Placement
   picks the provider; a copied `--type` limits it to the listed types, so the other provider is
   never tried and nothing reports it. Pass it only when the person running the step asks for that server.
   Check: `grep -rnE 'burst run.*--type' <the calling repo>` finds no fixed value.
2. **Renaming an internal name (function, flag file, record field) updates `CLAUDE.md` in the same
   change**, its "Rules" and `Files:` parts included.
   Check: `git grep -nF '<old name>'` finds nothing outside `CHANGELOG.md`.
3. **A test run writes nothing to the real system journal.** `log` in `burst` calls `logger -t burst`,
   so `test/test-burst.sh` must stub `logger` as it stubs `curl` and `ssh`; stub errors under the real
   tag look like production failures in a log review.
   Check: `journalctl -t burst` gains no stub lines during a test run. (Not met yet: the suite has
   no `logger` stub. Until it does, put a no-op `logger` first in `PATH` when you run it.)
