# Using burst from a coding agent

burst is one command an agent already knows how to call. Give it a rule for when to use it.

## Drop-in rule for CLAUDE.md / AGENTS.md
```markdown
## Heavy steps run on burst
Any step that would keep this machine's CPU busy for more than about a minute (npm install or
build, a test suite, ffmpeg, a Python batch) runs on a burst server, not here:

    burst run --dir <project dir> [--with node|uv|ffmpeg|build] [--get <path>] -- '<command>'

- `--dir` uploads the project (never node_modules/, .venv/, .env*, keys); `--get dist` copies a
  result back into it.
- It joins a running server that has room and starts a new one only when all are full.
- Quick steps (under a minute) stay here.
- If burst exits 2 (no capacity, no token), run the step here instead.
- If a later step will need burst, run `burst prewarm --with node --hold 15` early.
- Write the call as one plain command.
```

## A per-job cost footer
Set `BURST_RECORD_DIR` to the job's folder before the agent runs. Each step then appends one JSON
line to `$BURST_RECORD_DIR/burst.jsonl`:

```json
{"step":"build","provider":"DigitalOcean","type":"s-8vcpu-16gb","region":"fra1","secs":163,
 "cost":0.0065,"currency":"USD","billing":"per-second","exit":0,"cmd":"npm ci && npm run build",
 "reason":"new server: none running with room","local_busy":85,"setup_s":101,"wait_s":0}
```

Your runner can turn those lines into a footer under the agent's reply, for example
`☁️ DO s-8vcpu-16gb · fra1 · 2m 43s · $0.007`. Hetzner steps have `"cost": null` (they share an
hour already paid for), so show the hourly rate instead.

## Letting an agent call it safely
If your agent runs with an allowlist, allow the exact path of `burst` and check its arguments
rather than allowing `burst *`: `--dir` decides what gets uploaded, and `--get` writes into it.
A rule that has worked: allow `ls`, `avail`, `warm`, `cost`, `report`, `prewarm`, and `run` with
`--dir` inside the job's own folder or a git worktree, `--get` only with `--dir` in the job's
folder, relative and without `..`; ask for `rm` and a real `reap`.
