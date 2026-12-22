# burst providers

Each cloud is one bash file in this directory, sourced by `burst` at start. burst also loads
`$BURST_CONFIG_DIR/providers/*.sh` (default `~/.config/burst/providers/`), so you can add a provider
without forking: drop a file there. Built in: `hetzner.sh`, `digitalocean.sh`.

A provider never handles placement, sharing, budgets, records, host keys or the reaper: burst does
that for every provider alike. A provider only talks to its cloud.

## The contract
A file named `<p>.sh` (lowercase, a valid bash name) calls `provider_register <p>` and defines:

| Function | Returns |
|---|---|
| `<p>_name` | display name, e.g. `Hetzner` (reports, records, messages) |
| `<p>_tokens` | the config keys it reads, e.g. `HCLOUD_TOKEN`. burst reads them from the config file, refuses to pass them with `--secret`, and names them in errors |
| `<p>_enabled` | 0 when it can be used (its token is set) |
| `<p>_owns_type TYPE` | 0 for its server types. Use a prefix, e.g. `vu:vc2-8c-16gb`. Hetzner owns every type without a `:` |
| `<p>_owns_id ID` | 0 for its server ids, as burst stores them. Use a prefix, e.g. `vu-<id>`. Hetzner owns bare numbers |
| `<p>_billing` | `second` (an idle server is deleted at once) or `hour` (kept to minute `BURST_IDLE_AT_MIN` of its paid hour) |
| `<p>_currency` | `USD` or `EUR` (budgets count euros at `BURST_EUR_USD`) |
| `<p>_create TYPE LOC` | creates one server, LOC first if given. On success sets `SID SIP STYPE SLOC PRICE CREATED` and returns 0; returns 1 when nothing could be placed (call `skip "<why>"` per thing passed over); `die` on an unknown type or one over your price cap |
| `<p>_list` | this label's servers as a JSON array (shape below); return 1 with the error on stdout when the API did not answer: burst then treats them as **unknown, never gone** |
| `<p>_delete ID` | deletes one server; 0 on success |
| `<p>_avail` | prints types with capacity now and their prices |
| `<p>_doctor` | read-only checks; report with `d_ok "..."` / `d_fail "..."` |
| `<p>_retire_label OLD` | deletes what label OLD left (firewall, ssh key name, tags); 0 on success |

### What `_create` must do
1. **Firewall first**: SSH (tcp 22) in from `$SRC_IP/32` only (call `src_ip` to resolve it), applied
   to the new server. No firewall, no server: `skip` and return 1.
2. Register `$KEY.pub` as an ssh key (name it `$KEY_NAME`) if the cloud does not have it; find an
   existing one by fingerprint, since clouds refuse the same key twice.
3. Create from Ubuntu 24.04 with user data **`$UD`** exactly as given (the cloud-init template plus
   the host key burst pinned), labelled or tagged with `$OWNER` so `_list` finds it.
4. Wait for a public IPv4, then set `SID` (your id form), `SIP`, `STYPE` (the type as the user wrote
   it), `SLOC`, `PRICE` (per hour, in your currency), `CREATED` (epoch seconds).

### The `_list` shape (one element)
```json
{"id": "vu-123", "name": "burst-...", "status": "running", "created": "2026-12-01T10:00:00Z",
 "location": {"name": "fra"},
 "server_type": {"name": "vu:vc2-8c-16gb", "cores": 8,
                 "prices": [{"location": "fra", "price_hourly": {"net": "0.12"}}]},
 "public_net": {"ipv4": {"ip": "203.0.113.7"}}}
```
`status` is `running`, `initializing` or anything else (`deleting` is never joined).

### Helpers you can use
`log`, `die`, `skip`, `src_ip` (sets `$SRC_IP`), `d_ok`/`d_fail` (in `_doctor`), `jq`, `curl`.
Globals: `$OWNER` (label), `$KEY`/`$KEY_NAME`, `$UD`, `$MAX_EUR_H`/`$MAX_USD_H`, `SKIPS`.
Keep your own globals prefixed with the provider name.

## Testing a provider
`test/test-burst.sh` stubs curl and ssh. Add stub responses for your API next to the Hetzner and
DigitalOcean ones, and copy the "providers are plugins" block (a fake provider that touches no network)
to check that create, list, rm, reap with a failing list, avail and doctor all go through yours.
Then one real `burst run --type <yours> -- nproc`, and say in the PR what it cost.
