#!/usr/bin/env bash
# test-burst.sh — burst against stub curl/ssh/rsync. Creates no server, sends nothing, reads no real config.
# Variables set here are often read only inside the single-quoted strings that check() evals, which
# the linter cannot see: SC2034 (unused) and SC2016 (no expansion in single quotes) are expected.
# shellcheck disable=SC2034,SC2016
set -uo pipefail
HERE="$(cd "$(dirname "$0")" && pwd)"
BURST="$HERE/../burst"
T="$(mktemp -d)"; trap 'rm -rf "$T"' EXIT
mkdir -p "$T/stub" "$T/fix"
pass=0; fail=0
ok()  { echo "ok   $1"; pass=$((pass+1)); }
bad() { echo "FAIL $1"; fail=$((fail+1)); }
check() { if eval "$2"; then ok "$1"; else bad "$1"; fi; }

cat >"$T/stub/curl" <<'SH'
#!/usr/bin/env bash
out=""; method=GET; data=""; url=""
while (( $# )); do case "$1" in
  -o) out="$2"; shift 2 ;; -w|-H) shift 2 ;; -X) method="$2"; shift 2 ;; --data) data="$2"; shift 2 ;;
  -sS) shift ;; *) url="$1"; shift ;; esac; done
if [[ "$url" == https://ip.invalid* ]]; then echo "IPLOOKUP" >>"$FIX/calls"; printf '%s' "${PUBLIC_IP-198.51.100.200}" >"${out:-/dev/stdout}"; [[ -n "$out" ]] && printf 200; exit 0; fi
if [[ "$url" == https://hook.invalid* ]]; then echo "HOOK $data" >>"$FIX/calls"; exit 0; fi
if [[ "$url" == https://do.invalid/v2* ]]; then   # DigitalOcean
  path="${url#*/v2}"; echo "DO $method $path $data" >>"$FIX/calls"; code=200; body='{}'
  case "$method $path" in
    "GET /sizes"*) body='{"sizes":[{"slug":"s-8vcpu-16gb","price_hourly":0.14286,"vcpus":8,"memory":16384,"regions":["fra1","ams3","nyc1"]},{"slug":"s-8vcpu-16gb-amd","price_hourly":0.16667,"vcpus":8,"memory":16384,"regions":["fra1"]},{"slug":"s-8vcpu-16gb-intel","price_hourly":0.16667,"vcpus":8,"memory":16384,"regions":["fra1"]},{"slug":"c-8","price_hourly":0.25,"vcpus":8,"memory":16384,"regions":["lon1"]},{"slug":"c-16","price_hourly":0.5,"vcpus":16,"memory":32768,"regions":["lon1"]},{"slug":"c-32","price_hourly":0.952,"vcpus":32,"memory":65536,"regions":["fra1"]}]}'
      body="$(jq -c --arg out " ${DO_OUT_SLUGS:-} " '.sizes |= map(. as $z | .available = ($out | contains(" " + $z.slug + " ") | not))' <<<"$body")" ;;
    "GET /account/keys/"*) [[ -n "${DO_KEY_EXISTS:-}" ]] || { code=404; body='{"id":"not_found"}'; } ;;
    "POST /account/keys") code=201; body='{"ssh_key":{"id":9}}' ;;
    "POST /droplets")
      reg="$(jq -r .region <<<"$data")"
      if [[ " ${DO_FAIL_REGS:-} " == *" $reg "* ]]; then code=422; body='{"id":"unprocessable_entity","message":"region full"}'
      else code=202; body='{"droplet":{"id":555}}'; fi ;;
    "GET /droplets/"*) [[ -n "${DO_NO_IP:-}" ]] && body='{"droplet":{"networks":{"v4":[]}}}' \
      || body='{"droplet":{"networks":{"v4":[{"type":"private","ip_address":"10.0.0.5"},{"type":"public","ip_address":"198.51.100.5"}]}}}' ;;
    "GET /droplets?"*) [[ -n "${DO_LIST_FAIL:-}" ]] && { code=401; body='{"id":"Unauthorized","message":"Unable to authenticate you"}'; } \
      || body="$(cat "$FIX/droplets.json" 2>/dev/null || echo '{"droplets":[]}')" ;;
    "DELETE /droplets/"*) code=204; body='' ;;
    "POST /tags") code=201; body='{"tag":{}}' ;;
    "GET /firewalls"*) [[ -n "${DO_FW_DENY:-}" ]] && { code=403; body='{"id":"forbidden","message":"You are not authorized to perform this operation"}'; } \
      || body="$(cat "$FIX/dofw.json" 2>/dev/null || echo '{"firewalls":[]}')" ;;
    "POST /firewalls") code=202; body='{"firewall":{"id":"fw-do-1"}}' ;;
    "PUT /firewalls/"*) code=200; body='{"firewall":{"id":"fw-do-1"}}' ;;
  esac
  printf '%s' "$body" >"$out"; printf '%s' "$code"; exit 0
fi
path="${url#*/v1}"
echo "$method $path $data" >>"$FIX/calls"
code=200; body='{}'
P='"prices":[{"location":"nbg1","price_hourly":{"net":"0.0481000000"}},{"location":"hel1","price_hourly":{"net":"0.0481000000"}},{"location":"fsn1","price_hourly":{"net":"0.0481000000"}}]'
case "$method $path" in
  "GET /servers?"*) body="$(cat "$FIX/servers.json" 2>/dev/null || echo '{"servers":[]}')" ;;
  "GET /server_types?name=cx53") a=true; [[ -n "${CX53_OUT:-}" ]] && a=false
    body='{"server_types":[{"name":"cx53","locations":[{"name":"nbg1","available":'$a'},{"name":"hel1","available":'$a'},{"name":"fsn1","available":false}],'"$P"'}]}' ;;
  "GET /server_types?name=cpx41") body='{"server_types":[{"name":"cpx41","locations":[{"name":"ash","available":true},{"name":"hil","available":true}],"prices":[{"location":"ash","price_hourly":{"net":"0.0609000000"}},{"location":"hil","price_hourly":{"net":"0.0609000000"}}]}]}' ;;
  "GET /server_types?name=cpx42") body='{"server_types":[{"name":"cpx42","locations":[{"name":"nbg1","available":true},{"name":"hel1","available":true}],"prices":[{"location":"nbg1","price_hourly":{"net":"0.1314000000"}},{"location":"hel1","price_hourly":{"net":"0.1114000000"}}]}]}' ;;
  "GET /server_types?name=cx43") body='{"server_types":[{"name":"cx43","locations":[{"name":"nbg1","available":false}],"prices":[{"location":"nbg1","price_hourly":{"net":"0.0264000000"}}]}]}' ;;
  "GET /server_types?name=ccx63") body='{"server_types":[{"name":"ccx63","locations":[{"name":"nbg1","available":true}],"prices":[{"location":"nbg1","price_hourly":{"net":"1.1626000000"}}]}]}' ;;
  "GET /server_types?"*) body='{"server_types":[]}' ;;
  "GET /ssh_keys?"*) body="$(cat "$FIX/keys.json" 2>/dev/null || echo '{"ssh_keys":[]}')" ;;
  "POST /ssh_keys") code=201; body='{"ssh_key":{"id":7}}' ;;
  "POST /servers")
    [[ -n "${CREATE_DELAY:-}" ]] && /bin/sleep "$CREATE_DELAY"
    loc="$(jq -r .location <<<"$data")"
    if [[ " ${FAIL_LOCS:-} " == *" $loc "* ]]; then code=412; body='{"error":{"code":"resource_unavailable","message":"no capacity"}}'
    else code=201; body='{"server":{"id":77,"public_net":{"ipv4":{"ip":"192.0.2.77"}}}}'
      # the API lists what it created (the second of two racing runs must see it)
      t="$(jq -r .server_type <<<"$data")"; now="$(date -u +%FT%T+00:00)"
      cur="$(cat "$FIX/servers.json" 2>/dev/null || echo '{"servers":[]}')"
      jq -c --arg t "$t" --arg c "$now" '.servers += [{id:77, name:"burst-77", status:"initializing", created:$c,
        location:{name:"nbg1"}, server_type:{name:$t, cores:8, prices:[]}, public_net:{ipv4:{ip:"192.0.2.77"}}}]' \
        <<<"$cur" >"$FIX/servers.json"; fi ;;
  "DELETE /servers/"*) [[ -n "${DELETE_FAIL:-}" ]] && { code=500; body='{"error":{}}'; } ;;
  "GET /firewalls?"*) body="$(cat "$FIX/hzfw.json" 2>/dev/null || echo '{"firewalls":[]}')" ;;
  "POST /firewalls") code=201; body='{"firewall":{"id":5}}' ;;
  "POST /firewalls/"*"/actions/set_rules") code=201; body='{"actions":[]}' ;;
esac
printf '%s' "$body" >"$out"; printf '%s' "$code"
SH
cat >"$T/stub/ssh" <<'SH'
#!/usr/bin/env bash
cmd="${@: -1}"; echo "ssh $cmd" >>"$FIX/calls"; echo "$*" >>"$FIX/sshargs"
[[ "$cmd" == "flock /var/lock/burst-setup"* ]] && printf "%s" "$cmd" >"$FIX/setup.cmd"
[[ "$cmd" == *"burst-secrets && cat >"* ]] && { cat >"$FIX/secret.stdin"; exit "${SECRET_RC:-0}"; }
[[ "$cmd" == "while read -r n v"* ]] && printf "%s" "$cmd" >"$FIX/run.cmd"
[[ "$cmd" == true && -n "${SSH_HOSTKEY_BAD:-}" ]] && { echo "Host key verification failed." >&2; exit 255; }
[[ "$cmd" == true ]] && exit "${SSH_UP_RC:-0}"
if [[ "$cmd" == *"/proc/stat"* ]]; then   # BUSY_<last IP octet> % per server, else BUSY
  host="${@: -2:1}"; v="BUSY_${host##*.}"; echo "${!v:-${BUSY:-5}} 8"; exit 0
fi
if [[ "$cmd" == *loadavg* ]]; then   # LOAD_<last IP octet> per server, else LOAD
  host="${@: -2:1}"; v="LOAD_${host##*.}"; echo "${!v:-${LOAD:-0.10}} 8"; exit 0
fi
[[ "$cmd" == *"cd /work/"*"bash -lc"* ]] && cp "$BURST_STATE_DIR"/running/*.json "$FIX/" 2>/dev/null
[[ "$cmd" == "cd /work/"* ]] && exit "${CMD_RC:-0}"
[[ "$cmd" == "test -e /var/lib/burst/hardened"* ]] && exit "${HARDEN_RC:-0}"
exit 0
SH
cat >"$T/stub/rsync" <<'SH'
#!/usr/bin/env bash
echo "rsync $*" >>"$FIX/calls"; exit 0
SH
cat >"$T/stub/notify" <<'SH'
#!/usr/bin/env bash
echo "NOTIFY $1 :: $2" >>"$FIX/calls"
SH
cat >"$T/stub/setsid" <<'SH'
#!/usr/bin/env bash
exec /bin/sleep "${HOLD_SLEEP:-30}"
SH
cat >"$T/stub/sleep" <<'SH'
#!/usr/bin/env bash
exit 0
SH
cat >"$T/stub/logger" <<'SH'
#!/usr/bin/env bash
exit 0
SH
chmod +x "$T/stub/"*
# Tripwire: stands in front of the real logger for the whole suite, behind the stub dir. A call that
# misses the stub is noted here (and fails the last check) instead of reaching the system journal.
mkdir -p "$T/real"; printf '#!/usr/bin/env bash\necho "$*" >>"%s/real-logger"\n' "$T" >"$T/real/logger"
chmod +x "$T/real/logger"; export PATH="$T/real:$PATH"

S="$T/state"
reset() { rm -f "$T/fix/secret.stdin" "$T/fix/run.cmd" "$T/fix/sshargs" "$T/fix/calls" "$T/fix/servers.json" "$T/fix/keys.json" "$T/fix/droplets.json" "$T/fix/hzfw.json" "$T/fix/dofw.json"; rm -rf "$S"; touch "$T/fix/calls"; }
B() {
  env PATH="$T/stub:$PATH" FIX="$T/fix" HCLOUD_TOKEN=test BURST_STATE_DIR="$S" BURST_MAX_MONTH_USD= BURST_EUR_USD= BURST_SAMPLE_EVERY=0 \
    BURST_NOTIFY="$T/stub/notify" HCLOUD_API=https://api.invalid/v1 \
    BURST_ENV_FILE="$T/no-config" BURST_CONFIG_DIR="$T/no-config-dir" HOME="$T/home" DO_TOKEN= DO_API=https://do.invalid/v2 BURST_RECORD_DIR= BURST_NOTIFY="$T/stub/notify" BURST_WEBHOOK= BURST_TYPES= \
    BURST_CLOUD_INIT="$HERE/../cloud-init.yaml" BURST_SRC_IP=203.0.113.9 BURST_OWNER=testbox "$@" 2>"$T/err"
}
calls() { grep -c -- "$1" "$T/fix/calls"; }
ago() { echo $(( $(date +%s) - $1 * 60 )); }
iso_ago() { date -u -d "-$1 min" +%FT%T+00:00; }
pool() {  # pool ID TYPE AGE_MIN [KEEP] — a warm server the API also lists
  mkdir -p "$S/pool" "$S/jobs"
  echo "$1 192.0.2.$1 $2 nbg1 0.0481 $(ago "$3") ${4:-0} ${5:-h}" >"$S/pool/$1"
}
api_lists() {  # api_lists "ID:TYPE:AGE ..." -> servers.json
  local items="" i id type age
  for i in $1; do IFS=: read -r id type age <<<"$i"
    items+="${items:+,}{\"id\":$id,\"name\":\"burst-$id\",\"status\":\"running\",\"created\":\"$(iso_ago "$age")\",\"location\":{\"name\":\"nbg1\"},\"server_type\":{\"name\":\"$type\",\"cores\":8,\"prices\":[{\"location\":\"nbg1\",\"price_hourly\":{\"net\":\"0.0481\"}}]},\"public_net\":{\"ipv4\":{\"ip\":\"192.0.2.$id\"}}}"
  done
  echo "{\"servers\":[$items]}" >"$T/fix/servers.json"
}
running_job() {  # running_job NAME SID — a job held by a live process (this test shell)
  mkdir -p "$S/jobs"; echo "$$ $(awk '{print $22}' /proc/$$/stat) $2" >"$S/jobs/$1"
}
mkdir -p "$T/src"; echo hi >"$T/src/a.txt"

# 1 first job creates a server, which stays warm for the paid hour
reset; B "$BURST" run --dir "$T/src" --name build1 --get dist --with node -- 'npm run build'; rc=$?
check "create: exit 0" '[[ $rc == 0 ]]'
check "create: one server in nbg1, labelled" '[[ $(calls "POST /servers .*\"location\":\"nbg1\"") == 1 ]] && grep -q "\"burst\":\"1\"" "$T/fix/calls"'
check "create: ssh key registered" '[[ $(calls "POST /ssh_keys") == 1 ]]'
check "create: pool file written" '[[ "$(cut -d" " -f1,3,4 "$S/pool/77")" == "77 cx53 nbg1" ]]'
check "create: uploads to /work/build1, excludes node_modules" 'grep -q "rsync -az --exclude node_modules/ --exclude .venv/ .* root@192.0.2.77:/work/build1/" "$T/fix/calls"'
check "create: runs in /work/build1" '[[ $(calls "ssh cd /work/build1 ") == 1 ]]'
check "create: fetches dist from its own dir" 'grep -q "/work/build1/./dist" "$T/fix/calls"'
check "create: setup under a server-side lock, node once" 'grep -q "flock /var/lock/burst-setup" "$T/fix/calls" && grep -q "node_24.x" "$T/fix/calls"'
check "create: NOT deleted at minute 0 (paid hour)" '[[ $(calls DELETE) == 0 ]] && grep -q "stays warm" "$T/err"'
check "create: job row, no server row yet" '[[ $(cut -f3,5,7 "$S/jobs.tsv") == "77	build1	0" && ! -f "$S/ledger.tsv" ]]'
check "create: job file removed" '[[ ! -e "$S/jobs/build1" ]]'

# 2 idle at the end of the hour → the last job deletes it and the ledger bills 1 h
reset; B BURST_IDLE_AT_MIN=0 "$BURST" run -- true; rc=$?
check "idle due: deleted" '[[ $rc == 0 && $(calls "DELETE /servers/77") == 1 && ! -e "$S/pool/77" ]]'
check "idle due: ledger 1 billed h" '[[ $(cut -f3,4,5,7,8 "$S/ledger.tsv") == "77	cx53	nbg1	1	0.0481" ]]'

# 3 a warm server is reused: no create, own dir
reset; pool 42 cx53 10; api_lists "42:cx53:10"
B "$BURST" run --name second -- make; rc=$?
check "attach: no create" '[[ $rc == 0 && $(calls "POST /servers") == 0 ]]'
check "attach: runs on 42 in /work/second" 'grep -q "^ssh cd /work/second " "$T/fix/calls" && grep -q "attached to server 42" "$T/err"'
check "attach: kept warm (minute 10)" '[[ $(calls DELETE) == 0 ]]'

# 4 another job still running → not deleted, even when idle-due
reset; pool 42 cx53 55; api_lists "42:cx53:55"; running_job other 42
B "$BURST" run -- true
check "busy: not deleted while another job runs" '[[ $(calls DELETE) == 0 ]] && grep -q "1 other job(s) running" "$T/err"'
check "busy: other job file untouched" '[[ -f "$S/jobs/other" ]]'

# 5 a dead job's file is pruned → server deleted at minute 55
reset; pool 42 cx53 55; api_lists "42:cx53:55"; mkdir -p "$S/jobs"; echo "999999 1 42" >"$S/jobs/ghost"
B "$BURST" run -- true
check "dead job: pruned, server deleted" '[[ ! -e "$S/jobs/ghost" && $(calls "DELETE /servers/42") == 1 ]]'

# 6 type not allowed → no attach, creates its own
reset; pool 42 cpx41 10; api_lists "42:cpx41:10"
B "$BURST" run --type cx53 -- true
check "type mismatch: creates a cx53" '[[ $(calls "POST /servers") == 1 && -f "$S/pool/42" && -f "$S/pool/77" ]]'

# 7 pool file for a server the API no longer lists → dropped, new server
reset; pool 42 cx53 10
B "$BURST" run -- true
check "stale pool: dropped, new server" '[[ ! -e "$S/pool/42" && $(calls "POST /servers") == 1 ]]'

# 8 too old to attach (within an hour of the cap) → new server
reset; pool 42 cx53 310; api_lists "42:cx53:310"
B "$BURST" run -- true
check "old server: not attached" '[[ $(calls "POST /servers") == 1 ]]'

# 8b capacity: 8 cores = 4 job slots (BURST_CORES_PER_JOB 2), full load = 1.0 × cores
FOUR="running_job a 42; running_job b 42; running_job c 42; running_job d 42"
reset; pool 42 cx53 10; api_lists "42:cx53:10"; running_job a 42
B "$BURST" run -- true
check "room: 1 job of 4, low load → attach" '[[ $(calls "POST /servers") == 0 ]] && grep -q "attached to server 42" "$T/err"'
reset; pool 42 cx53 10; api_lists "42:cx53:10"; running_job a 42; running_job b 42; running_job c 42
B "$BURST" run -- true
check "3 of 4 jobs, low load → still attaches (fill before adding)" '[[ $(calls "POST /servers") == 0 ]]'
reset; pool 42 cx53 10; api_lists "42:cx53:10"; eval "$FOUR"
B "$BURST" run -- true
check "full by jobs (4 of 4) → second server" '[[ $(calls "POST /servers") == 1 && -f "$S/pool/77" ]] && grep -q "server 42 is full" "$T/err"'
reset; pool 42 cx53 10; api_lists "42:cx53:10"; running_job a 42
B BUSY_42=79 "$BURST" run -- true
check "CPU 79% busy → not full, attaches" '[[ $(calls "POST /servers") == 0 ]]'
reset; pool 42 cx53 10; api_lists "42:cx53:10"; running_job a 42
B BUSY_42=80 "$BURST" run -- true
check "CPU 80% busy → full, second server" '[[ $(calls "POST /servers") == 1 ]]'
reset; pool 42 cx53 10; pool 43 cx53 10; api_lists "42:cx53:10 43:cx53:10"; running_job a 42
B "$BURST" run -- true
check "two warm servers → the emptier one" '[[ $(calls "POST /servers") == 0 ]] && grep -q "attached to server 43" "$T/err"'
reset; pool 42 cx53 10; pool 43 cx53 10; api_lists "42:cx53:10 43:cx53:10"
B BUSY_42=30 BUSY_43=10 "$BURST" run -- true
check "equal jobs → the less busy" 'grep -q "attached to server 43" "$T/err"'
reset; pool 42 cx53 10; api_lists "42:cx53:10"; eval "$FOUR"
B BURST_MAX_SERVERS=1 "$BURST" run -- true; rc=$?
check "full at the server cap → shares it, no create" '[[ $rc == 0 && $(calls "POST /servers") == 0 ]] && grep -q "attached to server 42" "$T/err"'
reset; pool 42 cx53 10; api_lists "42:cx53:10"; eval "$FOUR"
B CX53_OUT=1 "$BURST" run --type cx53 -- true; rc=$?
check "full and no stock → shares the busy one" '[[ $rc == 0 && $(calls "POST /servers") == 0 ]] && grep -q "sharing busy server 42" "$T/err"'

reset; pool 42 cx53 10; api_lists "42:cx53:10"; running_job a 42
B LOAD_42=12.0 BUSY_42=20 "$BURST" run -- true
check "high load average but idle CPU (disk/network wait) → not full" '[[ $(calls "POST /servers") == 0 ]] && grep -q "attached to server 42" "$T/err"'
reset; pool 42 cx53 10; api_lists "42:cx53:10"; running_job a 42; running_job b 42; running_job c 42
B BUSY_42=10 "$BURST" run -- true
check "3 fresh jobs at 10% CPU → 4th still attaches (job cap 4 on 8 cores)" '[[ $(calls "POST /servers") == 0 ]]'
check "the CPU sample goes over ssh" 'grep -q "/proc/stat" "$T/fix/calls"'

# 8b2 --warm-only and warm
reset; B "$BURST" run --warm-only -- true; rc=$?
check "warm-only, none up → exit 75, no create" '[[ $rc == 75 && $(calls "POST /servers") == 0 ]] && grep -q "run the step locally" "$T/err"'
reset; pool 42 cpx41 10; api_lists "42:cpx41:10"; eval "$FOUR"
B "$BURST" run --warm-only -- true; rc=$?
check "warm-only: warm server FULL → 75 (run locally), no create, no attach" '[[ $rc == 75 && $(calls "POST /servers") == 0 && $(calls "ssh cd") == 0 ]]'
reset; pool 42 cpx41 10; api_lists "42:cpx41:10"; running_job a 42
B "$BURST" run --warm-only -- true; rc=$?
check "warm-only: any type with room → attaches" '[[ $rc == 0 && $(calls "POST /servers") == 0 ]] && grep -q "attached to server 42" "$T/err"'
reset; pool 42 cx53 10; api_lists "42:cx53:10"; running_job a 42
B BUSY_42=95 "$BURST" run --warm-only -- true; rc=$?
check "warm-only: full by CPU → 75" '[[ $rc == 75 && $(calls "ssh cd") == 0 ]]'
reset; pool 42 cx53 10; api_lists "42:cx53:10"; eval "$FOUR"
B "$BURST" run -- true; rc=$?
check "heavy job while the warm one is full → new server" '[[ $rc == 0 && $(calls "POST /servers") == 1 ]]'
reset; pool 42 cpx41 10; api_lists "42:cpx41:10"
B "$BURST" run --warm-only --type cx53 -- true; rc=$?
check "warm-only with --type: other type → 75" '[[ $rc == 75 && $(calls "POST /servers") == 0 ]]'
reset; B "$BURST" warm >"$T/out"; rc=$?
check "warm: none → exit 1, no API call" '[[ $rc == 1 && ! -s "$T/out" && $(calls GET) == 0 ]]'
reset; pool 42 cx53 70; running_job a 42; B "$BURST" warm >"$T/out"; rc=$?
check "warm: lists server, jobs and minute" '[[ $rc == 0 ]] && grep -qP "^42\tcx53\tnbg1\tjobs:1\tminute:10$" "$T/out"'

# 8c the paid-hour rule follows the CURRENT hour
reset; pool 42 cx53 70; api_lists "42:cx53:70"; B "$BURST" reap
check "minute 70 idle → kept for its second hour" '[[ $(calls DELETE) == 0 ]]'
reset; pool 42 cx53 112; api_lists "42:cx53:112"; B "$BURST" reap
check "minute 112 idle → deleted" '[[ $(calls "DELETE /servers/42") == 1 ]]'
reset; pool 42 cx53 65; api_lists "42:cx53:65"; B "$BURST" run -- true
check "job ending at minute 65 → server kept" '[[ $(calls DELETE) == 0 ]] && grep -q "now 5" "$T/err"'

# 8d two runs started together create ONE server (the lock); the second attaches to it
reset
B CREATE_DELAY=1 "$BURST" run --name r1 -- true & p1=$!
B CREATE_DELAY=1 "$BURST" run --name r2 -- true 2>"$T/err2" & p2=$!
wait $p1; wait $p2
check "race: one create for two simultaneous runs" '[[ $(calls "POST /servers") == 1 ]]'
check "race: both jobs ran" '[[ $(calls "ssh cd /work/r1 ") == 1 && $(calls "ssh cd /work/r2 ") == 1 ]]'

# 8e secrets never leave
reset; B "$BURST" run --dir "$T/src" -- true
check "upload excludes env/key files" 'grep -qF -e "--exclude .env* --exclude .dev.vars* --exclude *.pem --exclude *.key" "$T/fix/calls"'

# 9 command fails → its exit code
reset; B CMD_RC=7 "$BURST" run -- false; rc=$?
check "cmd fail: exit 7, job row says 7" '[[ $rc == 7 && $(cut -f7 "$S/jobs.tsv") == 7 ]]'

# 10 location and type fallback
reset; B FAIL_LOCS=nbg1 "$BURST" run -- true
check "location fallback: nbg1 then hel1" '[[ $(calls "POST /servers") == 2 && $(cut -d" " -f4 "$S/pool/77") == hel1 ]]'
reset; B FAIL_LOCS="nbg1 hel1" "$BURST" run --type cx53 -- true; rc=$?
check "capacity: fsn1 (unavailable) never tried" '[[ $rc == 2 && $(calls "POST /servers") == 2 ]] && ! grep -q "\"location\":\"fsn1\"" "$T/fix/calls"'
reset; B CX53_OUT=1 "$BURST" run -- true; rc=$?
check "default types: cx53 full → cpx42 in its cheapest location (hel1)" '[[ $rc == 0 && $(cut -d" " -f3,4,5 "$S/pool/77") == "cpx42 hel1 0.1114000000" ]]'
reset; B "$BURST" run --type cpx42 --location nbg1 -- true
check "explicit --location goes first" '[[ $(cut -d" " -f4 "$S/pool/77") == nbg1 ]]'
reset; B "$BURST" run --type cpx41 -- true
check "US-only type lands in a US location" '[[ $(cut -d" " -f4 "$S/pool/77") == ash ]]'
reset; B "$BURST" run --type cx43,cpx41 -- true; rc=$?
check "type list: out-of-stock first → second" '[[ $rc == 0 && $(cut -d" " -f3 "$S/pool/77") == cpx41 ]]'
reset; B "$BURST" run --type cx43 -- true; rc=$?
check "no capacity anywhere → refused, no create" '[[ $rc == 2 && $(calls "POST /servers") == 0 ]]'

# 11 refusals
reset; B "$BURST" run --type ccx63 -- true; rc=$?
check "price cap: refused" '[[ $rc == 2 && $(calls "POST /servers") == 0 ]]'
reset; B "$BURST" run --type nope -- true; rc=$?
check "unknown type: refused" '[[ $rc == 2 && $(calls "POST /servers") == 0 ]]'
reset; api_lists "1:cpx41:5 2:cpx41:5 3:cpx41:5 4:cpx41:5 5:cpx41:5"
B "$BURST" run --type cx53 -- true; rc=$?
check "server cap: refused" '[[ $rc == 2 && $(calls "POST /servers") == 0 ]]'
reset; B "$BURST" run --dir "$T/src"; rc=$?
check "no command: refused" '[[ $rc == 2 && $(calls "POST") == 0 ]]'
reset; B "$BURST" run --with java -- true; rc=$?
check "bad preset: refused" '[[ $rc == 2 && $(calls "POST") == 0 ]]'
reset; B "$BURST" run --name '../x' -- true; rc=$?
check "bad name: refused" '[[ $rc == 2 && $(calls "POST /servers") == 0 ]]'
reset; pool 42 cx53 10; api_lists "42:cx53:10"; running_job dup 42
B "$BURST" run --name dup -- true; rc=$?
check "duplicate running name: refused" '[[ $rc == 2 && $(calls "ssh cd") == 0 && -f "$S/jobs/dup" ]]'
reset; mkdir -p "$S"; ssh-keygen -q -t ed25519 -N '' -f "$S/burst_key"
echo '{"ssh_keys":[{"public_key":"ssh-ed25519 AAAAdifferent x"}]}' >"$T/fix/keys.json"
B "$BURST" run -- true; rc=$?
check "key mismatch: refused before create" '[[ $rc == 2 && $(calls "POST /servers") == 0 ]]'
reset; env PATH="$T/stub:$PATH" FIX="$T/fix" BURST_ENV_FILE="$T/none" BURST_STATE_DIR="$S" HOME="$T/home" HCLOUD_TOKEN= DO_TOKEN= "$BURST" ls 2>/dev/null; rc=$?
check "no token: exit 2" '[[ $rc == 2 ]]'

# 12 ssh never up → exit 3; server kept for its hour
reset; B SSH_UP_RC=255 BURST_SSH_WAIT_S=0 "$BURST" run -- true; rc=$?
check "ssh down: exit 3, command never ran" '[[ $rc == 3 && $(calls "ssh cd /work") == 0 && ! -e "$S/jobs/"* ]]'

# 13 --keep → never deleted by its job
reset; B BURST_IDLE_AT_MIN=0 "$BURST" run --keep -- true
check "keep: not deleted, pool keep=1" '[[ $(calls DELETE) == 0 && $(cut -d" " -f7 "$S/pool/77") == 1 ]]'

# 14 delete fails → notify
reset; B BURST_IDLE_AT_MIN=0 DELETE_FAIL=1 "$BURST" run -- true
check "delete fail: notifies" '[[ $(calls "NOTIFY burst: server 77 not deleted") == 1 ]]'

# 15 capacity gate
reset; B LOAD=9.5 BURST_LOAD_WAIT_S=0 "$BURST" run -- true; rc=$?
check "load gate: busy server → waits, then starts" '[[ $rc == 0 ]] && grep -q "starting anyway" "$T/err" && [[ $(calls "ssh cd /work") == 1 ]]'
reset; B "$BURST" run -- true
check "load gate: idle server → no wait" '! grep -q "busy" "$T/err"'

# 16 reap
reset; pool 42 cx53 55; pool 43 cx53 55; pool 44 cx53 20; api_lists "42:cx53:55 43:cx53:55 44:cx53:20 45:cx53:3"
running_job busy 43
B "$BURST" reap --dry-run >"$T/out"
check "reap dry-run: lists, deletes nothing, marks nothing" 'grep -q "would delete 42 (idle" "$T/out" && grep -q "would mark 45 .*unknown" "$T/out" && [[ $(calls DELETE) == 0 && $(calls NOTIFY) == 0 && ! -e "$S/unknown/45" ]]'
B "$BURST" reap; rc=$?
check "reap: unknown server only marked on the first round" '[[ -e "$S/unknown/45" && $(calls "DELETE /servers/45") == 0 ]]'
B "$BURST" reap
check "reap: idle at minute 55 deleted" '[[ $(calls "DELETE /servers/42") == 1 && ! -e "$S/pool/42" ]]'
check "reap: busy server kept" '[[ $(calls "DELETE /servers/43") == 0 ]]'
check "reap: minute-20 idle server kept (paid hour)" '[[ $(calls "DELETE /servers/44") == 0 ]]'
check "reap: unknown on the second round → deleted + notify, mark cleared" '[[ $(calls "DELETE /servers/45") == 1 && ! -e "$S/unknown/45" ]] && grep -q "NOTIFY burst: servers reaped.*45 burst-45 had no local record" "$T/fix/calls"'
check "reap: normal idle delete alone is silent" '! grep -q "NOTIFY.*42" "$T/fix/calls"'
reset; pool 42 cx53 370; api_lists "42:cx53:370"; running_job stuck 42
B "$BURST" reap
check "reap: over the cap → deleted even with a job, notify" '[[ $(calls "DELETE /servers/42") == 1 ]] && grep -q "over the 360 min cap with 1 job" "$T/fix/calls"'
reset; pool 42 cx53 55 1; api_lists "42:cx53:55"
B "$BURST" reap
check "reap: keep server not idle-deleted" '[[ $(calls DELETE) == 0 ]]'
reset; pool 42 cx53 10
B "$BURST" reap
check "reap: pool file of a gone server dropped" '[[ ! -e "$S/pool/42" && $(calls DELETE) == 0 ]]'

# 17 rm refuses a non-burst id; rm writes the ledger for a pooled one
reset; api_lists "6:cx53:5"; B "$BURST" rm 99; rc=$?
check "rm: refuses non-burst id" '[[ $rc == 2 && $(calls DELETE) == 0 ]]'
reset; pool 6 cx53 5; api_lists "6:cx53:5"; B "$BURST" rm 6; rc=$?
check "rm: pooled server deleted with ledger row" '[[ $rc == 0 && $(cut -f3 "$S/ledger.tsv") == 6 && ! -e "$S/pool/6" ]]'

# 18 cost
reset; mkdir -p "$S"
printf '2026-11-30T10:00:00Z\tx\t1\tcx53\tnbg1\t55\t1\t0.0481\n2026-11-30T12:00:00Z\tx\t2\tcx53\tnbg1\t110\t2\t0.0962\n2026-10-01T00:00:00Z\tx\t3\tcx53\tnbg1\t5\t1\t0.0481\n' >"$S/ledger.tsv"
printf '2026-11-30T10:01:00Z\tx\t1\tcx53\ta\t5\t0\n2026-11-30T10:02:00Z\tx\t1\tcx53\tb\t9\t0\n2026-11-30T12:00:00Z\tx\t2\tcx53\tc\t9\t0\n' >"$S/jobs.tsv"
check "cost: month sum" '[[ "$(B "$BURST" cost 2026-11)" == "2026-11: 2 server(s), 3 job(s), 3.0 billed h, €0.14 + \$0.00 net" ]]'
printf '2026-11-30T13:00:00Z\tx\tdo-5\tdo:s-8vcpu-16gb\tfra1\t12\t0.2000\t0.0286\tUSD\n' >>"$S/ledger.tsv"
check "cost: USD kept apart" '[[ "$(B "$BURST" cost 2026-11)" == "2026-11: 3 server(s), 3 job(s), 3.2 billed h, €0.14 + \$0.03 net" ]]'

# 19 DigitalOcean
D() { B DO_TOKEN=test DO_API=https://do.invalid/v2 BURST_DO_IP_WAIT_S=6 "$@"; }
do_lists() {  # do_lists "ID:AGE ..." -> droplets.json (tagged for this box)
  local items="" i id age
  for i in $1; do IFS=: read -r id age <<<"$i"
    items+="${items:+,}{\"id\":$id,\"name\":\"burst-d$id\",\"status\":\"active\",\"created_at\":\"$(iso_ago "$age")\",\"region\":{\"slug\":\"fra1\"},\"size_slug\":\"s-8vcpu-16gb\",\"vcpus\":8,\"size\":{\"price_hourly\":0.14286},\"networks\":{\"v4\":[{\"type\":\"public\",\"ip_address\":\"198.51.100.$id\"}]}}"
  done
  echo "{\"droplets\":[$items]}" >"$T/fix/droplets.json"
}
dpool() { mkdir -p "$S/pool" "$S/jobs"; echo "do-$1 198.51.100.$1 do:s-8vcpu-16gb fra1 0.14286 $(ago "$2") 0 h" >"$S/pool/do-$1"; }
reset; D CX53_OUT=1 "$BURST" run -- true; rc=$?
check "do: cx53 out of stock → DigitalOcean next" '[[ $rc == 0 && $(cut -d" " -f1,2,3,4,5 "$S/pool/do-555" 2>/dev/null; [[ -f "$S/ledger.tsv" ]] && cut -f3,4,5 "$S/ledger.tsv") == *"do-555"* ]]'
check "do: droplet tagged, ubuntu 24.04, our key" 'grep -q "DO POST /droplets .*\"region\":\"fra1\".*\"image\":\"ubuntu-24-04-x64\".*\"tags\":\[\"burst\",\"burst-owner-" "$T/fix/calls" && [[ $(calls "DO POST /account/keys") == 1 ]]'
check "do: runs on the public IP" 'grep -q "^ssh cd /work/" "$T/fix/calls" && grep -q "198.51.100.5" "$T/err"'
check "do: idle at once → deleted (per-second billing, no paid hour)" '[[ $(calls "DO DELETE /droplets/555") == 1 && ! -e "$S/pool/do-555" ]]'
check "do: ledger in USD, per second, 60 s minimum" '[[ $(cut -f3,4,5,7,8,9 "$S/ledger.tsv") == "do-555	do:s-8vcpu-16gb	fra1	0.0167	0.0024	USD" ]]'
check "do: hetzner not tried after DO worked" '[[ $(calls "^POST /servers") == 0 ]]'
reset; D CX53_OUT=1 DO_KEY_EXISTS=1 DO_FAIL_REGS=fra1 "$BURST" run -- true
check "do: region full → next region (ams3), key not re-registered" 'grep -q "\"region\":\"ams3\"" "$T/fix/calls" && [[ $(calls "DO POST /account/keys") == 0 ]]'
reset; D CX53_OUT=1 DO_NO_IP=1 "$BURST" run -- true; rc=$?
check "do: no IP → droplet deleted, falls through to cpx42" '[[ $rc == 0 && $(calls "DO DELETE /droplets/555") -ge 1 && $(calls "^POST /servers") == 1 ]] && grep -q "cpx42" "$S/pool/77"'
reset; B CX53_OUT=1 "$BURST" run -- true
check "do: no token → skipped quietly, cpx42" 'grep -q "no DigitalOcean token" "$T/err" && [[ $(calls "^DO ") == 0 ]] && [[ -f "$S/pool/77" ]]'
reset; D "$BURST" run -- true
check "do first: with a token, DigitalOcean before any Hetzner" '[[ $(calls "^POST /servers") == 0 && -f "$S/ledger.tsv" ]] && grep -q "do:s-8vcpu-16gb	fra1" "$S/ledger.tsv"'
reset; D DO_OUT_SLUGS="s-8vcpu-16gb" "$BURST" run -- true
check "do first: shared 8 vCPU out → the AMD one" 'grep -q "do:s-8vcpu-16gb-amd" "$S/ledger.tsv"'
reset; D DO_OUT_SLUGS="s-8vcpu-16gb s-8vcpu-16gb-amd s-8vcpu-16gb-intel" "$BURST" run -- true
check "do first: shared all out → dedicated c-8 in lon1" 'grep -q "do:c-8	lon1" "$S/ledger.tsv"'
reset; D DO_OUT_SLUGS="s-8vcpu-16gb s-8vcpu-16gb-amd s-8vcpu-16gb-intel c-8" "$BURST" run -- true
check "do first: every DO size out → Hetzner cx53" '[[ $(calls "DO POST /droplets") == 0 ]] && grep -q "cx53" "$S/pool/77"'
reset; D "$BURST" run --type do:c-16 -- true; rc=$?
check "do: c-16 (\$0.50) is under the new \$0.60 cap" '[[ $rc == 0 ]] && grep -q "do:c-16" "$S/ledger.tsv"'
reset; D "$BURST" run --type do:c-32 -- true; rc=$?
check "do: c-32 (\$0.95) is over it → refused" '[[ $rc == 2 && $(calls "DO POST /droplets") == 0 ]]'
reset; D BURST_MAX_USD_H=0.10 "$BURST" run --type do:s-8vcpu-16gb -- true; rc=$?
check "do: over the USD cap → refused" '[[ $rc == 2 && $(calls "DO POST /droplets") == 0 ]]'
reset; D "$BURST" run --type do:nope -- true; rc=$?
check "do: unknown size → refused" '[[ $rc == 2 && $(calls "DO POST /droplets") == 0 ]]'
reset; dpool 556 10; do_lists "556:10"; running_job a do-556
D "$BURST" run --warm-only -- true; rc=$?
check "do: a busy-but-roomy droplet is warm too" '[[ $rc == 0 ]] && grep -q "attached to server do-556" "$T/err"'
check "do: ...and stays while its other job runs" '[[ $(calls "DO DELETE") == 0 ]]'
reset; dpool 556 10; do_lists "556:10 557:3"; D "$BURST" reap; D "$BURST" reap
check "reap: idle droplet deleted at once, silently" '[[ $(calls "DO DELETE /droplets/556") == 1 ]] && ! grep -q "NOTIFY.*556" "$T/fix/calls"'
check "reap: unknown droplet deleted + notify" '[[ $(calls "DO DELETE /droplets/557") == 1 ]] && grep -q "NOTIFY burst: servers reaped.*do-557" "$T/fix/calls"'
reset; dpool 556 10; do_lists "556:10"; D "$BURST" rm do-556; rc=$?
check "rm do-<id>: deleted, USD ledger row" '[[ $rc == 0 && $(cut -f3,9 "$S/ledger.tsv") == "do-556	USD" ]]'
reset; do_lists "556:10"; D "$BURST" ls >"$T/out"
check "ls: lists droplets as do-<id>" 'grep -qP "^do-556\tburst-d556\tdo:s-8vcpu-16gb\tfra1\t198.51.100.556\trunning" "$T/out"'
reset; dpool 556 10; do_lists "556:10"; api_lists "42:cx53:10"; pool 42 cx53 10
D "$BURST" reap
check "reap: idle droplet deleted, idle Hetzner kept for its hour" '[[ $(calls "DELETE /servers/42") == 0 && $(calls "DO DELETE /droplets/556") == 1 ]]'


# 20 prewarm, holds, and the step record for a per-job cost footer
reset; D "$BURST" prewarm --with node --hold 10 >"$T/out"; rc=$?
hold="$(cd "$S/jobs" && for f in hold-*; do [[ -e "$f" ]] && echo "$f"; done)"
check "prewarm: exit 0, droplet created, node installed, nothing run" '[[ $rc == 0 && -f "$S/pool/do-555" ]] && grep -q "node_24.x" "$T/fix/calls" && [[ $(calls "ssh cd /work") == 0 ]]'
check "prewarm: a hold job with a live process keeps it" '[[ -n "$hold" ]] && read -r hp hs hsid <"$S/jobs/$hold" && kill -0 "$hp" && [[ $hsid == do-555 && $(calls "DO DELETE") == 0 ]]'
hp="$(awk '{print $1}' "$S/jobs/$hold" 2>/dev/null)"
cp "$S/pool/do-555" "$T/pool.keep"; do_lists "555:2"
D "$BURST" run --name later -- make; rc=$?
check "run after prewarm: attaches, takes the hold over" '[[ $rc == 0 && $(calls "DO POST /droplets") == 1 ]] && grep -q "attached to server do-555" "$T/err" && grep -q "took over prewarm hold" "$T/err" && [[ ! -e "$S/jobs/$hold" ]] && ! kill -0 "$hp" 2>/dev/null'
check "run after prewarm: droplet deleted when the step ends" '[[ $(calls "DO DELETE /droplets/555") == 1 ]]'
reset; dpool 556 20; do_lists "556:20"; mkdir -p "$S/jobs"; echo "999999 1 do-556" >"$S/jobs/hold-x"; D "$BURST" reap
check "expired hold (process gone) → droplet reaped" '[[ $(calls "DO DELETE /droplets/556") == 1 && ! -e "$S/jobs/hold-x" ]]'
reset; D "$BURST" prewarm --hold 61; rc=$?
check "prewarm: hold over 60 min refused" '[[ $rc == 2 && $(calls "DO POST") == 0 ]]'
reset; D "$BURST" prewarm -- make; rc=$?
check "prewarm: a command refused" '[[ $rc == 2 ]]'
reset; D "$BURST" run --hold 5 -- make; rc=$?
check "run --hold refused" '[[ $rc == 2 ]]'
reset; mkdir -p "$T/jobdir"; rm -f "$T/jobdir/burst.jsonl"
D BURST_RECORD_DIR="$T/jobdir" "$BURST" run --name build -- 'npm run build'
check "record: DigitalOcean step with its own per-second cost" 'jq -e "select(.step==\"build\" and .provider==\"DigitalOcean\" and .type==\"s-8vcpu-16gb\" and .region==\"fra1\" and .server==\"do-555\" and .billing==\"per-second\" and .currency==\"USD\" and .cost==0.0024 and .exit==0 and .cmd==\"npm run build\")" "$T/jobdir/burst.jsonl" >/dev/null'
rm -f "$T/jobdir/burst.jsonl"; reset
B BURST_RECORD_DIR="$T/jobdir" "$BURST" run --name t2 -- 'npm test'
check "record: Hetzner step, per-hour, no own cost" 'jq -e "select(.provider==\"Hetzner\" and .type==\"cx53\" and .billing==\"per-hour\" and .cost==null and .currency==\"EUR\")" "$T/jobdir/burst.jsonl" >/dev/null'
rm -f "$T/jobdir/burst.jsonl"; reset; D BURST_RECORD_DIR="$T/jobdir" "$BURST" prewarm --hold 5
check "record: prewarm marked with its hold" 'jq -e "select(.prewarm==true and .hold_min==5)" "$T/jobdir/burst.jsonl" >/dev/null'
for f in "$S"/jobs/hold-*; do [[ -f "$f" ]] && kill "$(awk '{print $1}' "$f")" 2>/dev/null; done
mkdir -p "$T/outer"; reset; BURST_RECORD_DIR="$T/outer" B "$BURST" run -- true
check "record: the caller's own job dir is blanked in tests (no file there)" '[[ -z "$(ls -A "$T/outer")" ]]'

# 21 Burst tab data: reasons, the central log, the sampler, sample collection
reset; D CX53_OUT=1 DO_OUT_SLUGS="s-8vcpu-16gb s-8vcpu-16gb-amd s-8vcpu-16gb-intel c-8" "$BURST" run --name r1 -- make
check "central log: every step, even without a job dir" '[[ -f "$S/steps.jsonl" ]] && jq -e "select(.step==\"r1\" and .job==\"\")" "$S/steps.jsonl" >/dev/null'
check "reason: new server, with what was skipped" 'jq -er "select(.step==\"r1\") | .reason" "$S/steps.jsonl" | grep -q "^new server: none running with room; skipped: do:s-8vcpu-16gb: not available;.*cx53: out of stock everywhere"'
check "local CPU recorded as a number" 'jq -e "select(.step==\"r1\") | .local_busy | numbers" "$S/steps.jsonl" >/dev/null'
check "epoch start/end and setup/wait seconds recorded" 'jq -e "select(.step==\"r1\") | (.t0|numbers) and (.t1|numbers) and (.setup_s|numbers) and (.wait_s|numbers)" "$S/steps.jsonl" >/dev/null'
check "hardening and sampler checked on the server" 'grep -q "^ssh test -e /var/lib/burst/hardened && sshd -T" "$T/fix/calls"'
check "samples fetched after the step" 'grep -q "rsync -az -e .*root@192.0.2.77:/var/lib/burst/samples.tsv $S/samples/77.tsv" "$T/fix/calls"'
reset; pool 42 cx53 10; api_lists "42:cx53:10"; running_job a 42
B BUSY_42=23 "$BURST" run --name r2 -- make
check "reason: joined, with the server's jobs and CPU" '[[ "$(jq -r "select(.step==\"r2\") | .reason" "$S/steps.jsonl")" == "joined 42 (1 of 4 jobs, CPU 23%)" ]]'
reset; pool 42 cx53 10; api_lists "42:cx53:10"; eval "$FOUR"
B BURST_MAX_SERVERS=1 "$BURST" run --name r3 -- make
check "reason: shared a full server, says why" 'jq -r "select(.step==\"r3\") | .reason" "$S/steps.jsonl" | grep -q "^shared busy 42 (4 of 4 jobs, CPU 5%)"'
reset; pool 42 cx53 10; api_lists "42:cx53:10"; eval "$FOUR"
B "$BURST" run --name r4 -- make
check "reason: new server names the full one" 'jq -r "select(.step==\"r4\") | .reason" "$S/steps.jsonl" | grep -q "^new server: 42 full: 4 of 4 jobs, CPU 5%"'
reset; dpool 556 55; do_lists "556:55"; D "$BURST" reap
check "samples fetched before a server is deleted" 'grep -q "root@198.51.100.556:/var/lib/burst/samples.tsv $S/samples/do-556.tsv" "$T/fix/calls" && [[ $(calls "DO DELETE /droplets/556") == 1 ]]'

# 22 security: firewall first, cloud-init template on every create, hardening verified
reset; B "$BURST" run --name s1 -- true
check "hz: firewall created: ssh from this box only, applied to burst servers by label" 'grep -q "^POST /firewalls .*\"port\":\"22\".*\"source_ips\":\[\"203.0.113.9/32\"\].*\"selector\":\"burst=1,owner=" "$T/fix/calls"'
check "hz: server created with the template and the firewall" 'grep -q "^POST /servers .*\"user_data\":\"#cloud-config.*\"firewalls\":\[{\"firewall\":5}\]" "$T/fix/calls"'
reset; echo '{"firewalls":[{"id":5,"rules":[{"direction":"in","protocol":"tcp","port":"22","source_ips":["203.0.113.9/32"]}]}]}' >"$T/fix/hzfw.json"
B "$BURST" run -- true
check "hz: an up-to-date firewall is reused, not touched" '[[ $(calls "^POST /firewalls") == 0 ]] && grep -q "\"firewalls\":\[{\"firewall\":5}\]" "$T/fix/calls"'
reset; echo '{"firewalls":[{"id":5,"rules":[{"direction":"in","protocol":"tcp","port":"22","source_ips":["198.51.100.1/32"]}]}]}' >"$T/fix/hzfw.json"
B "$BURST" run -- true
check "hz: this box's IP changed → rule updated" '[[ $(calls "^POST /firewalls/5/actions/set_rules .*203.0.113.9/32") == 1 ]]'
reset; B BURST_SRC_IP=bogus "$BURST" run --type cx53 -- true; rc=$?
check "hz: no usable source IP → no firewall → no server" '[[ $rc == 2 && $(calls "^POST /servers") == 0 ]] && grep -q "no Hetzner firewall, not creating" "$T/err"'
reset; B HARDEN_RC=1 "$BURST" run -- true; rc=$?
check "a server that is not hardened is not used (exit 4, command never ran)" '[[ $rc == 4 && $(calls "ssh cd /work") == 0 ]] && grep -q "not hardened" "$T/err"'
reset; B BURST_CLOUD_INIT=/nonexistent "$BURST" run -- true; rc=$?
check "template missing → refused before any create" '[[ $rc == 2 && $(calls "POST /servers") == 0 ]]'
reset; D "$BURST" run -- true
check "do: firewall created by tag: ssh in from this box only, all out" 'grep -q "^DO POST /firewalls .*\"ports\":\"22\",\"sources\":{\"addresses\":\[\"203.0.113.9/32\"\]}.*\"tags\":\[\"burst-owner-" "$T/fix/calls" && [[ $(calls "DO POST /tags") == 1 ]]'
check "do: droplet created with the template" 'grep -q "^DO POST /droplets .*\"user_data\":\"#cloud-config" "$T/fix/calls"'
reset; D DO_FW_DENY=1 "$BURST" run -- true; rc=$?
check "do: token cannot manage firewalls → no droplet, falls through to Hetzner" '[[ $rc == 0 && $(calls "DO POST /droplets") == 0 && $(calls "^POST /servers") == 1 ]] && grep -q "no DigitalOcean firewall, not creating" "$T/err"'
reset; echo '{"firewalls":[{"id":"fw-do-1","name":"burst-testbox","inbound_rules":[{"sources":{"addresses":["198.51.100.1/32"]}}]}]}' >"$T/fix/dofw.json"
D "$BURST" run -- true
check "do: this box's IP changed → firewall updated" '[[ $(calls "DO PUT /firewalls/fw-do-1") == 1 && $(calls "DO POST /firewalls") == 0 ]]'
reset; pool 42 cx53 10 0 -; api_lists "42:cx53:10"
B "$BURST" run -- true
check "a warm server from before the template (no h mark) is not joined: new one" '[[ $(calls "^POST /servers") == 1 ]] && grep -q "predates the template" "$T/err" && grep -q " h$" "$S/pool/77"'
reset; B "$BURST" run --keep -- true
check "keep sets field 7 and keeps the h mark" '[[ "$(cut -d" " -f7,8 "$S/pool/77")" == "1 h" ]]'
check "template is ASCII only (DigitalOcean's cloud-init skipped the whole file over one em dash)" '! LC_ALL=C grep -q "[^[:print:][:space:]]" "$HERE/../cloud-init.yaml"'
reset; B HARDEN_RC=1 "$BURST" run -- true
check "not hardened → the server's own evidence is printed" 'grep -q "^ssh cloud-init status --long" "$T/fix/calls"'
check "template: key-only SSH, no forwarding, sampler as a service" 'grep -q "PasswordAuthentication no" "$HERE/../cloud-init.yaml" && grep -q "AllowTcpForwarding no" "$HERE/../cloud-init.yaml" && grep -q "burst-sampler.service" "$HERE/../cloud-init.yaml" && grep -q "^ssh_pwauth: false" "$HERE/../cloud-init.yaml"'

# 23 a provider list that does not answer means "unknown", never "none"
reset; dpool 556 10; do_lists "556:10"; running_job a do-556
D DO_FW_DENY= DO_LIST_FAIL=1 "$BURST" reap
check "DO list fails → the droplet's record is kept, nothing deleted, no notify" '[[ -f "$S/pool/do-556" && $(calls "DO DELETE") == 0 && $(calls NOTIFY) == 0 ]]'
D "$BURST" reap
check "...and the next answering round sees it as known (no unknown mark)" '[[ -f "$S/pool/do-556" && ! -e "$S/unknown/do-556" && $(calls "DO DELETE") == 0 ]]'
reset; dpool 556 10; do_lists "556:10"
D DO_LIST_FAIL=1 "$BURST" run --name x -- true
check "DO list fails → its warm droplet is neither joined nor forgotten" '[[ -f "$S/pool/do-556" ]] && grep -q "do-556: its provider.s list did not answer" "$T/err" && ! grep -q "attached to server do-556" "$T/err"'
reset; do_lists "557:3"; mkdir -p "$S/jobs"; running_job a do-557; D "$BURST" reap
check "unknown server with a running local job → record recreated, never deleted" '[[ -f "$S/pool/do-557" && $(calls "DO DELETE") == 0 && $(calls NOTIFY) == 0 ]]'
reset; do_lists "557:3"; D "$BURST" reap; rm -f "$T/fix/droplets.json"; D "$BURST" reap
check "unknown mark dropped when the server is gone" '[[ ! -e "$S/unknown/do-557" && $(calls "DO DELETE") == 0 ]]'

# 24 the generic tool: optional providers, public IP, config file, notify, reaper, report
reset; D HCLOUD_TOKEN= "$BURST" run --name only-do -- true; rc=$?
check "DO token only: runs on DO, never calls Hetzner" '[[ $rc == 0 ]] && ! grep -q "^GET /servers\|^POST /servers\|^GET /ssh_keys" "$T/fix/calls" && grep -q "do-555" "$S/ledger.tsv"'
reset; B HCLOUD_TOKEN=test "$BURST" run --type do:s-8vcpu-16gb -- true; rc=$?
check "Hetzner token only: do: types skipped, nothing created" '[[ $rc == 2 && $(calls "DO POST") == 0 ]] && grep -q "no DigitalOcean token" "$T/err"'
reset; D HCLOUD_TOKEN= "$BURST" run --type cx53 -- true; rc=$?
check "no Hetzner token: Hetzner types skipped" '[[ $rc == 2 ]] && grep -q "cx53: no Hetzner token; skipped" "$T/err"'
reset; B BURST_SRC_IP= BURST_IP_URL=https://ip.invalid "$BURST" run --type cx53 -- true
check "firewall source = the public IPv4 looked up" '[[ $(calls IPLOOKUP) -ge 1 ]] && grep -q "\"source_ips\":\[\"198.51.100.200/32\"\]" "$T/fix/calls"'
reset; B BURST_SRC_IP= BURST_IP_URL=https://ip.invalid PUBLIC_IP=garbage "$BURST" run --type cx53 -- true; rc=$?
check "no public IPv4 → no firewall → no server" '[[ $rc == 2 && $(calls "^POST /servers") == 0 ]] && grep -q "no public IPv4" "$T/err"'
reset; mkdir -p "$T/cfg"; printf 'HCLOUD_TOKEN="from-file"\nDO_TOKEN=\n$(touch %s/pwned)\ntouch %s/pwned2\n' "$T" "$T" >"$T/cfg/env"
env PATH="$T/stub:$PATH" FIX="$T/fix" BURST_STATE_DIR="$S" HOME="$T/home" HCLOUD_TOKEN= DO_TOKEN= BURST_ENV_FILE="$T/cfg/env" \
  HCLOUD_API=https://api.invalid/v1 "$BURST" ls >/dev/null 2>"$T/err"; rc=$?
check "config file: token read from it, never run as shell" '[[ $rc == 0 && ! -e "$T/pwned" && ! -e "$T/pwned2" ]] && grep -q "^GET /servers" "$T/fix/calls"'
reset; dpool 556 10; do_lists "556:10 557:3"; mkdir -p "$S/unknown"; touch "$S/unknown/do-557"
D BURST_NOTIFY= BURST_WEBHOOK=https://hook.invalid/x "$BURST" reap
check "notify: webhook gets a JSON POST with title and message" 'grep -q "^HOOK {\"title\":\"burst: servers reaped\",\"message\":\"Deleted: do-557" "$T/fix/calls"'
reset; dpool 556 10; do_lists "556:10 557:3"; mkdir -p "$S/unknown"; touch "$S/unknown/do-557"
D BURST_NOTIFY= BURST_WEBHOOK= "$BURST" reap; rc=$?
check "notify: neither set → logged only, reap still succeeds" '[[ $rc == 0 && $(calls "DO DELETE /droplets/557") == 1 ]] && grep -q "burst: servers reaped: Deleted" "$T/err"'
mkdir -p "$T/home2"; cat >"$T/stub/systemctl" <<'SH'
#!/usr/bin/env bash
echo "SYSTEMCTL $*" >>"$FIX/calls"; exit 0
SH
chmod +x "$T/stub/systemctl"; reset
env PATH="$T/stub:$PATH" FIX="$T/fix" HOME="$T/home2" XDG_CONFIG_HOME= BURST_STATE_DIR="$S" "$BURST" install-reaper >"$T/out" 2>&1
check "install-reaper: user units written, ExecStart is this burst, timer enabled" 'grep -q "^ExecStart=$(readlink -f "$BURST") reap$" "$T/home2/.config/systemd/user/burst-reap.service" && grep -q "^OnUnitActiveSec=5min" "$T/home2/.config/systemd/user/burst-reap.timer" && grep -q "SYSTEMCTL --user enable --now burst-reap.timer" "$T/fix/calls" && grep -q "Environment=BURST_STATE_DIR=$S" "$T/home2/.config/systemd/user/burst-reap.service"'
printf '#!/usr/bin/env bash\nexit 1\n' >"$T/stub/systemctl"; reset
env PATH="$T/stub:$PATH" FIX="$T/fix" HOME="$T/home2" "$BURST" install-reaper >"$T/out" 2>&1
check "install-reaper: no systemd user session → prints the cron line" 'grep -q "^\*/5 \* \* \* \* .*burst reap" "$T/out"'
rm -f "$T/stub/systemctl"
reset; mkdir -p "$S/samples"
printf '%s\n' '{"step":"zz","server":"do-9","provider":"DigitalOcean","type":"s-8vcpu-16gb","region":"fra1","start":"2026-12-01T04:45:00Z","t0":1796100300,"t1":1796100350,"secs":50,"cost":0.002,"currency":"USD","exit":1,"cmd":"npm test","reason":"joined do-9 (1 of 4 jobs, CPU 10%)","local_busy":20,"wait_s":10}' '{"step":"b","server":"do-9","provider":"DigitalOcean","type":"s-8vcpu-16gb","region":"fra1","start":"2026-12-01T04:40:00Z","t0":1796100000,"t1":1796100100,"secs":100,"cost":0.004,"currency":"USD","exit":0,"cmd":"npm run build","reason":"new server: none running with room","local_busy":85,"wait_s":0}' \
  >"$S/steps.jsonl"
for x in $(seq 1796100000 5 1796100095); do echo "$x 90 30"; done >"$S/samples/do-9.tsv"
B "$BURST" report 2026-12 >"$T/out"
check "report: totals line" 'grep -q "^2 step(s): 50% started a new server, average wait 5s" "$T/out"'
check "report: step on one line, its reason on the next (indented), no literal \\n" 'grep -qx "2026-12-01 04:40 UTC · DigitalOcean s-8vcpu-16gb fra1 · 100s · \$0.004 · npm run build" "$T/out" && grep -qx "    ↳ new server: none running with room · this machine 85% busy · cpu during 90%" "$T/out" && ! grep -qF "\\n" "$T/out"'
check "report: steps in time order whatever the file order" '[[ "$(grep -o "^2026-12-01 [0-9:]* UTC" "$T/out" | tr "\\n" " ")" == "2026-12-01 04:40 UTC 2026-12-01 04:45 UTC " ]]'
check "report: failed step shows its exit code" 'grep -q "\$0.002 · exit 1 · npm test" "$T/out"'
reset; mkdir -p "$T/jobx"; D BURST_RECORD_DIR="$T/jobx" "$BURST" run --name r -- true
check "record dir: step copied there, job = its folder name" 'jq -e "select(.job==\"jobx\")" "$T/jobx/burst.jsonl" >/dev/null && jq -e "select(.job==\"jobx\")" "$S/steps.jsonl" >/dev/null'

# owner label: hostname + machine-id hash by default, validated when set
printf '#!/usr/bin/env bash\necho Ubuntu\n' >"$T/stub/hostname"; chmod +x "$T/stub/hostname"
printf 'abc\n' >"$T/mid1"; printf 'xyz\n' >"$T/mid2"; h1="m$(printf abc | sha256sum | cut -c1-10)"; h2="m$(printf xyz | sha256sum | cut -c1-10)"
reset; B BURST_OWNER= BURST_MACHINE_ID_FILE="$T/mid1" "$BURST" ls >/dev/null
check "owner: default is a machine-id hash, no hostname in it" 'grep -q "label_selector=burst%3D1,owner%3D$h1 " "$T/fix/calls" && ! grep -qi "ubuntu" "$T/fix/calls"'
reset; B BURST_OWNER= BURST_MACHINE_ID_FILE="$T/mid2" "$BURST" ls >/dev/null
check "owner: two machines both called ubuntu get different labels" 'grep -q "owner%3D$h2 " "$T/fix/calls" && [[ "$h1" != "$h2" ]]'
reset; B BURST_OWNER= BURST_MACHINE_ID_FILE="$T/none" "$BURST" ls >/dev/null
check "owner: no machine-id → a hash of the hostname, not the hostname" 'grep -q "owner%3Dm$(printf host:Ubuntu | sha256sum | cut -c1-10) " "$T/fix/calls"'
reset; B BURST_OWNER= BURST_MACHINE_ID_FILE="$T/mid1" DO_TOKEN=test "$BURST" run -- true
check "owner: DO tag and firewall use the same default label" 'grep -q "\"tags\":\[\"burst\",\"burst-owner-$h1\"\]" "$T/fix/calls" && grep -q "^DO POST /firewalls .*\"name\":\"burst-$h1\"" "$T/fix/calls"'
reset; B BURST_OWNER='a b;x' "$BURST" ls >/dev/null; rc=$?
check "owner: an invalid BURST_OWNER is refused before any API call" '[[ $rc == 2 && ! -s "$T/fix/calls" ]] && grep -q "must be 1-63" "$T/err"'
reset; B BURST_OWNER=my-box "$BURST" ls >/dev/null
check "owner: an explicit BURST_OWNER is used as is" 'grep -q "owner%3Dmy-box " "$T/fix/calls"'
rm -f "$T/stub/hostname"

# --get: relative paths inside the job dir only; fetched as data with --safe-links
for g in /etc/passwd ../x dist/../../x .. "a/../b"; do
  reset; B "$BURST" run --get "$g" -- true; rc=$?
  check "get: '$g' refused before any server" '[[ $rc == 2 && $(calls "POST /servers") == 0 ]] && grep -q "relative path inside the job dir" "$T/err"'
done
reset; B "$BURST" run --dir "$T/src" --get dist --get 'out/a..b' -- true; rc=$?
check "get: fetch is -rltp --safe-links (no -a: no devices or owners), a '..' inside a name is fine" '[[ $rc == 0 ]] && grep -q "^rsync -rltpz --safe-links --relative .*/work/.*/\./dist " "$T/fix/calls" && grep -q "/\./out/a\.\.b " "$T/fix/calls" && ! grep -q "^rsync -az --relative" "$T/fix/calls"'

# host-key pinning: burst makes the host key, sends it in user_data, checks it strictly
reset; B "$BURST" run --name hk -- true; rc=$?
ud="$(grep -m1 '^POST /servers ' "$T/fix/calls" | sed 's/^POST \/servers //' | jq -r .user_data)"
check "hostkey: user_data = template + ssh_keys with an ed25519 private key, no generated keys" '[[ $rc == 0 ]] && grep -q "^#cloud-config" <<<"$ud" && grep -q "^ssh_genkeytypes: \[\]" <<<"$ud" && grep -q "^ssh_deletekeys: true" <<<"$ud" && grep -q "^    -----BEGIN OPENSSH PRIVATE KEY-----" <<<"$ud" && grep -q "^  ed25519_public: ssh-ed25519 " <<<"$ud"'
check "hostkey: user_data is valid YAML with the key under ssh_keys" '! python3 -c "import yaml" 2>/dev/null || timeout 30 python3 -c "import sys,yaml; d=yaml.safe_load(sys.stdin); assert d[\"ssh_keys\"][\"ed25519_private\"].startswith(\"-----BEGIN\"); assert d[\"ssh_pwauth\"] is False" <<<"$ud"'
pub="$(grep "^  ed25519_public: " <<<"$ud" | sed "s/^  ed25519_public: //")"
check "hostkey: known_hosts pinned to that key at the server IP" '[[ "$(cat "$S/known_hosts.77")" == "192.0.2.77 $pub" && "$(cat "$S/hostkeys/77.pub")" == "$pub" ]]'
check "hostkey: every ssh to the new server is strict" 'grep -q "192.0.2.77" "$T/fix/sshargs" && ! grep "192.0.2.77" "$T/fix/sshargs" | grep -qv "StrictHostKeyChecking=yes"'
check "hostkey: no private key left on this disk" '! grep -rlq "PRIVATE KEY" "$S" --exclude=burst_key && ! ls -d "$S"/hk.* 2>/dev/null'
reset; D "$BURST" run --name hkd --keep -- true
check "hostkey: DigitalOcean droplets get the same (user_data has ssh_keys, known_hosts at the droplet IP)" 'grep "^DO POST /droplets" "$T/fix/calls" | grep -q "ed25519_private" && grep -q "^198.51.100.5 ssh-ed25519 " "$S/known_hosts.do-555"'
reset; pool 42 cx53 10; api_lists "42:cx53:10"; B "$BURST" run --name legacy -- true
check "hostkey: a server from before pinning (no hostkeys file) still works, accept-new" 'grep "192.0.2.42" "$T/fix/sshargs" | grep -q "StrictHostKeyChecking=accept-new" && [[ $(calls "^POST /servers") == 0 ]]'
reset; dpool 556 10; do_lists "556:10"; mkdir -p "$S/hostkeys"; echo x >"$S/hostkeys/do-556.pub"; echo x >"$S/known_hosts.do-556"
D "$BURST" rm do-556 >/dev/null 2>&1
check "hostkey: deleting a server removes its pinned key" '[[ ! -e "$S/hostkeys/do-556.pub" && ! -e "$S/known_hosts.do-556" ]]'
printf '#cloud-config\nssh_keys:\n  rsa_private: x\n' >"$T/ci-bad.yaml"
reset; B BURST_CLOUD_INIT="$T/ci-bad.yaml" "$BURST" run -- true; rc=$?
check "hostkey: a template that sets ssh_keys itself is refused (it would fight the pin)" '[[ $rc == 2 && $(calls "POST /servers") == 0 ]] && grep -q "burst adds those itself" "$T/err"'

reset; pool 42 cx53 10; api_lists "42:cx53:10"; B SSH_HOSTKEY_BAD=1 BURST_SSH_WAIT_S=5 "$BURST" run --name mitm -- true; rc=$?
check "hostkey: a server answering with another host key is named as such, exit 4, command never runs" '[[ $rc == 4 ]] && grep -q "not the one burst made" "$T/err" && [[ $(calls "ssh cd /work/") == 0 ]]'

# upload filters: secret patterns, .burstignore, --include, a .git/config holding a token
mkdir -p "$T/up/.git"; echo x >"$T/up/a.txt"; printf 'dist-cache/\n*.log\n' >"$T/up/.burstignore"
printf '[remote "origin"]\n\turl = https://x-access-token:ghs_abc@github.com/o/r.git\n' >"$T/up/.git/config"
reset; B "$BURST" run --dir "$T/up" --name up1 -- true; rc=$?
up="$(grep '^rsync -az ' "$T/fix/calls" | head -1)"
check "upload: secret patterns excluded (.npmrc, keys, cloud creds, tfstate)" '[[ $rc == 0 ]] && for x in .npmrc .pypirc .netrc "id_ed25519\*" .aws/ "credentials\*.json" "\*.tfstate" "\*.p12" "\*.keystore" .git-credentials; do grep -q -- "--exclude $x " <<<"$up" || exit 1; done'
check "upload: .burstignore read as an exclude file" 'grep -q -- "--exclude-from=$T/up/.burstignore" <<<"$up"'
check "upload: .git/config with a token in a remote URL is not uploaded, with a warning" 'grep -q -- "--exclude /.git/config" <<<"$up" && grep -q "has credentials in a remote URL" "$T/err"'
printf '[remote "origin"]\n\turl = git@github.com:o/r.git\n' >"$T/up/.git/config"; rm "$T/up/.burstignore"
reset; B "$BURST" run --dir "$T/up" --name up2 --include .npmrc -- true
up="$(grep '^rsync -az ' "$T/fix/calls" | head -1)"
check "upload: an ssh remote is fine (no warning, .git/config uploaded), no .burstignore → no exclude-from" '! grep -q "/.git/config" <<<"$up" && ! grep -q "exclude-from" <<<"$up" && ! grep -q "credentials in a remote URL" "$T/err"'
check "upload: --include comes before the secret excludes (rsync: first match wins)" '[[ "$up" == *"--include .npmrc "*"--exclude .npmrc "* ]]'

# monthly budget (BURST_MAX_MONTH_USD)
ledger() {  # ledger COST CCY [MONTH] — one deleted server's row
  mkdir -p "$S"; printf '%s\t%s\t1\tcx53\tnbg1\t60\t1\t%s\t%s\n' "${3:-$(date -u +%Y-%m)}-01T00:00:00Z" "${3:-$(date -u +%Y-%m)}-01T01:00:00Z" "$1" "$2" >>"$S/ledger.tsv"
}
reset; ledger 8.5 USD; B BURST_MAX_MONTH_USD=10 "$BURST" run --name b1 -- true; rc=$?
B BUSY=95 BURST_MAX_MONTH_USD=10 "$BURST" run --name b2 -- true
check "budget: at 80% a server is still created and one notice is sent (not one per run)" '[[ $rc == 0 && $(calls "^POST /servers") == 2 && $(calls "NOTIFY burst: 80% of the monthly budget") == 1 ]]'
reset; ledger 10.2 USD; B BURST_MAX_MONTH_USD=10 "$BURST" run --name b3 -- true; rc=$?
check "budget: reached → no server created, exit 2, says why" '[[ $rc == 2 && $(calls "POST /servers") == 0 ]] && grep -q "monthly budget reached" "$T/err"'
reset; ledger 9.2 EUR; B BURST_MAX_MONTH_USD=10 "$BURST" run --name b4 -- true; rc=$?
check "budget: euros count at BURST_EUR_USD (9.2 € × 1.10 ≥ 10 $)" '[[ $rc == 2 && $(calls "POST /servers") == 0 ]]'
reset; ledger 9.2 EUR; B BURST_MAX_MONTH_USD=10 BURST_EUR_USD=1.0 "$BURST" run --name b5 -- true; rc=$?
check "budget: with BURST_EUR_USD=1.0 the same 9.2 € is under budget" '[[ $rc == 0 && $(calls "^POST /servers") == 1 ]]'
reset; ledger 50 USD 2020-01; B BURST_MAX_MONTH_USD=10 "$BURST" run --name b6 -- true; rc=$?
check "budget: other months do not count" '[[ $rc == 0 && $(calls "^POST /servers") == 1 ]]'
reset; ledger 10.2 USD; pool 42 cx53 10; api_lists "42:cx53:10"; B BUSY=95 BURST_MAX_MONTH_USD=10 "$BURST" run --name b7 -- true; rc=$?
check "budget: reached but a (full) warm server exists → shared, not refused, reason says budget" '[[ $rc == 0 && $(calls "^POST /servers") == 0 ]] && jq -e "select(.step==\"b7\") | .reason | test(\"monthly budget reached\")" "$S/steps.jsonl" >/dev/null && [[ ! -e "$S/hostkeys/42.pub" ]]'
reset; ledger 9 USD; mkdir -p "$S/pool"; echo "do-9 198.51.100.9 do:s-8vcpu-16gb fra1 0.5 $(ago 120) 0 h" >"$S/pool/do-9"
B BURST_MAX_MONTH_USD=10 "$BURST" cost >"$T/out"
check "budget: burst cost counts running servers too (9 + 2 h × 0.5 = 10.00)" 'grep -q "^budget: \$10.00 of \$10 this month" "$T/out"'
reset; ledger 50 USD; B "$BURST" run --name b8 -- true; rc=$?; B "$BURST" cost >"$T/out"
check "budget: unset → no limit, no budget line" '[[ $rc == 0 && $(calls "^POST /servers") == 1 ]] && ! grep -q "^budget:" "$T/out"'

# doctor: read-only checks
cat >"$T/stub/systemctl" <<'SH'
#!/usr/bin/env bash
[[ "$1" == --user && "$2" == is-active ]] && { [[ "${REAPER:-}" == user ]]; exit; }
[[ "$1" == is-active ]] && { [[ "${REAPER:-}" == system ]]; exit; }
exit 1
SH
printf '#!/usr/bin/env bash\n[[ "${REAPER:-}" == cron ]] && echo "*/5 * * * * /x/burst reap"\nexit 0\n' >"$T/stub/crontab"
printf '#!/usr/bin/env bash\necho "${LINGER:-yes}"\n' >"$T/stub/loginctl"
chmod +x "$T/stub/systemctl" "$T/stub/crontab" "$T/stub/loginctl"
reset; B REAPER=user DO_TOKEN=test "$BURST" doctor >"$T/out"; rc=$?
check "doctor: a good setup → exit 0, 0 FAIL, label and IP shown" '[[ $rc == 0 ]] && grep -q "^0 FAIL, 0 WARN" "$T/out" && grep -q "label: burst-testbox" "$T/out" && grep -q "firewall source: 203.0.113.9" "$T/out" && grep -q "DigitalOcean token reads" "$T/out"'
check "doctor: creates and deletes nothing" '! grep -qE "^(DO )?(POST|DELETE|PUT) " "$T/fix/calls"'
reset; B HCLOUD_TOKEN= REAPER=user "$BURST" doctor >"$T/out"; rc=$?
check "doctor: no token → FAIL, exit 1" '[[ $rc == 1 ]] && grep -q "^FAIL  no provider token" "$T/out"'
reset; B REAPER=user DO_TOKEN=test DO_FW_DENY=1 "$BURST" doctor >"$T/out"; rc=$?
check "doctor: a DO token without firewall scope → FAIL naming the scope" '[[ $rc == 1 ]] && grep -q "^FAIL  DigitalOcean token cannot firewall:read" "$T/out" && ! grep -q "DigitalOcean token reads" "$T/out"'
reset; B "$BURST" doctor >"$T/out"; rc=$?
check "doctor: no reaper → FAIL (servers would never be deleted)" '[[ $rc == 1 ]] && grep -q "^FAIL  no reaper" "$T/out"'
reset; B REAPER=cron "$BURST" doctor >"$T/out"; rc=$?
check "doctor: a cron reaper counts" '[[ $rc == 0 ]] && grep -q "^ok    reaper: cron" "$T/out"'
reset; B REAPER=system "$BURST" doctor >"$T/out"; rc=$?
check "doctor: a system timer counts (this box)" '[[ $rc == 0 ]] && grep -q "^ok    reaper: systemd timer" "$T/out"'
reset; B REAPER=user LINGER=no "$BURST" doctor >"$T/out"; rc=$?
check "doctor: user timer without linger → WARN, still exit 0" '[[ $rc == 0 ]] && grep -q "^WARN  reaper is a user timer without linger" "$T/out"'
reset; B REAPER=user BURST_SRC_IP=192.168.1.5 "$BURST" doctor >"$T/out"; rc=$?
check "doctor: a private firewall source → FAIL" '[[ $rc == 1 ]] && grep -q "is a private address" "$T/out"'
printf '#cloud-config\n# caf\xc3\xa9\n' >"$T/ci-utf8.yaml"
reset; B REAPER=user BURST_CLOUD_INIT="$T/ci-utf8.yaml" "$BURST" doctor >"$T/out"; rc=$?
check "doctor: a non-ASCII template → FAIL" '[[ $rc == 1 ]] && grep -q "non-ASCII" "$T/out"'
printf 'HCLOUD_TOKEN=test\nBURST_OWNER=fromfile\n' >"$T/doctor.cfg"; chmod 644 "$T/doctor.cfg"
reset; B REAPER=user HCLOUD_TOKEN= BURST_OWNER= BURST_ENV_FILE="$T/doctor.cfg" "$BURST" doctor >"$T/out"; rc=$?
check "doctor: a config file other users can read → WARN; BURST_OWNER read from it" '[[ $rc == 0 ]] && grep -q "^WARN  config $T/doctor.cfg is mode 644" "$T/out" && grep -q "label: burst-fromfile" "$T/out" && grep -q "owner%3Dfromfile " "$T/fix/calls"'
rm -f "$T/stub/systemctl" "$T/stub/crontab" "$T/stub/loginctl"
cat >"$T/stub/systemctl" <<'SH'
#!/usr/bin/env bash
exit 0
SH
chmod +x "$T/stub/systemctl"; reset
env PATH="$T/stub:$PATH" FIX="$T/fix" HOME="$T/home3" XDG_CONFIG_HOME= BURST_STATE_DIR="$S" BURST_OWNER=lab-1 BURST_MAX_MONTH_USD=20 "$BURST" install-reaper >"$T/out" 2>&1
check "install-reaper: BURST_OWNER and the budget go into the unit (a reaper under another label deletes nothing)" 'grep -q "^Environment=BURST_OWNER=lab-1$" "$T/home3/.config/systemd/user/burst-reap.service" && grep -q "^Environment=BURST_MAX_MONTH_USD=20$" "$T/home3/.config/systemd/user/burst-reap.service"'
rm -f "$T/stub/systemctl"

# presets: pinned, nothing piped from a URL into a shell; the remote setup script parses
reset; B "$BURST" run --with node,uv,ffmpeg,build --name pre -- true; rc=$?
setupcmd="$(cat "$T/fix/setup.cmd")"
eval "set -- $setupcmd"; script="${5:-}"
check "presets: the remote setup script is valid bash" '[[ $rc == 0 && -n "$script" ]] && bash -n <<<"$script"'
check "presets: no curl | bash / | sh anywhere" '! grep -qE "\| *(sudo +)?(ba)?sh( |$)" <<<"$script"'
check "presets: node from NodeSource apt with the signing key fingerprint checked" 'grep -q "gpg --show-keys --with-colons" <<<"$script" && grep -q "= 6F71F525282841EEDAF851B42F59B5F99B1BE0B4 ]" <<<"$script" && grep -q "signed-by=/etc/apt/keyrings/nodesource.gpg\] https://deb.nodesource.com/node_24.x nodistro main" <<<"$script"'
check "presets: uv is a fixed release, sha256 checked before unpacking" 'grep -q "releases/download/0.13.10/uv-\$a-unknown-linux-gnu.tar.gz" <<<"$script" && grep -q "sha256sum -c" <<<"$script" && [[ $(grep -n "sha256sum -c" <<<"$script" | cut -d: -f1) -lt $(grep -n "tar xzf /tmp/uv.tgz" <<<"$script" | cut -d: -f1) ]]'
# run the uv part for real against a fake tarball: a wrong sum stops it, a right one installs
mkdir -p "$T/uvt/bin" "$T/uvt/pkg/uv-x86_64-unknown-linux-gnu"; echo fake >"$T/uvt/pkg/uv-x86_64-unknown-linux-gnu/uv"; echo fake >"$T/uvt/pkg/uv-x86_64-unknown-linux-gnu/uvx"
tar czf "$T/uvt/good.tgz" -C "$T/uvt/pkg" uv-x86_64-unknown-linux-gnu; echo tampered >"$T/uvt/bad.tgz"
uvpart="${script#*if need uv; then }"; uvpart="${uvpart%%; touch /var/lib/burst/uv*}"
uvpart="$(sed "s|/tmp/uv.tgz|$T/uvt/dl.tgz|g; s|-C /usr/local/bin|-C $T/uvt/bin|" <<<"$uvpart")"
printf '#!/usr/bin/env bash\nwhile (( $# )); do [[ "$1" == -o ]] && { cp "$UVSRC" "$2"; shift 2; continue; }; shift; done\n' >"$T/uvt/curl"; chmod +x "$T/uvt/curl"
printf '#!/usr/bin/env bash\necho x86_64\n' >"$T/uvt/uname"; chmod +x "$T/uvt/uname"
good_sum="$(sha256sum "$T/uvt/good.tgz" | cut -d" " -f1)"
UVSRC="$T/uvt/bad.tgz" PATH="$T/uvt:$PATH" bash -c "$uvpart" >/dev/null 2>"$T/uverr"; rc=$?
check "presets: uv with a tampered download → stops, nothing installed" '[[ $rc != 0 && ! -e "$T/uvt/bin/uv" ]] && grep -q "does not match the pinned sha256" "$T/uverr"'
UVSRC="$T/uvt/good.tgz" PATH="$T/uvt:$PATH" bash -c "${uvpart//bf65ac1a0af10f92c522d91ac096c7c0a39657647b155577e7836c2cbbb4526c/$good_sum}" 2>"$T/uverr"; rc=$?
check "presets: uv with a matching download → uv and uvx installed" '[[ $rc == 0 && -f "$T/uvt/bin/uv" && -f "$T/uvt/bin/uvx" ]]'

# version: one place, and the changelog has its section
v="$(sed -n 's/^BURST_VERSION=\([^ ]*\).*/\1/p' "$BURST")"
check "version: burst --version prints BURST_VERSION" '[[ "$("$BURST" --version)" == "burst $v" ]]'
check "version: CHANGELOG.md has a section for it" 'grep -q "^## $v\( \|$\)" "$HERE/../CHANGELOG.md"'
"$BURST" >"$T/usage" 2>&1
check "usage: --help prints it on stdout and exits 0; an unknown command exits 2" '"$BURST" --help 2>/dev/null | cmp -s - "$T/usage" && ! "$BURST" nosuch >/dev/null 2>&1'
check "usage: lists every command up to report and --version" 'grep -q "burst report" "$T/usage" && grep -q "burst --version" "$T/usage" && ! grep -q "run options" "$T/usage"'

# --secret NAME: value over ssh stdin into /dev/shm, read and deleted before the command
val=$'pa ss"$(id)`x`\'\n line2 '
reset; mkdir -p "$T/jobsec"; B DEMO_SECRET="$val" OTHER_ONE=two BURST_RECORD_DIR="$T/jobsec" "$BURST" run --secret DEMO_SECRET --secret OTHER_ONE --name sec1 -- 'make deploy'; rc=$?
check "secret: run ok, sent as NAME base64 lines on ssh stdin" '[[ $rc == 0 ]] && [[ "$(awk "\$1==\"DEMO_SECRET\"{print \$2}" "$T/fix/secret.stdin" | base64 -d)" == "$val" ]] && [[ "$(awk "\$1==\"OTHER_ONE\"{print \$2}" "$T/fix/secret.stdin" | base64 -d)" == two ]]'
check "secret: the value is nowhere else (calls, ssh args, stderr, step records)" '! grep -rqF "pa ss" "$T/fix/calls" "$T/fix/sshargs" "$T/err" "$S/steps.jsonl" "$T/jobsec" && ! grep -qF "$(printf %s "$val" | base64 -w0)" "$T/fix/calls"'
check "secret: written with umask 077 under /dev/shm, removed after the run" 'grep -q "umask 077; mkdir -p /dev/shm/burst-secrets && cat >/dev/shm/burst-secrets/sec1" "$T/fix/calls" && grep -q "^ssh rm -f /dev/shm/burst-secrets/sec1$" "$T/fix/calls"'
# run the remote prelude for real: it exports the exact value and deletes the file before the command
mkdir -p "$T/shm"; cp "$T/fix/secret.stdin" "$T/shm/sec1"; mkdir -p "$T/work/sec1"
runcmd="$(sed "s|/dev/shm/burst-secrets|$T/shm|g; s|cd /work/sec1|cd $T/work/sec1|; s|bash -lc make\\\\ deploy|bash -c 'printf %s \"\$DEMO_SECRET\" >got; ls $T/shm >left'|" "$T/fix/run.cmd")"
bash -c "$runcmd"
check "secret: the prelude exports the exact value (quotes, newlines) and deletes the file first" '[[ "$(cat "$T/work/sec1/got")" == "$val" && ! -s "$T/work/sec1/left" ]]'
reset; B "$BURST" run --secret NOT_SET_ANYWHERE -- true; rc=$?
check "secret: an unset variable → refused before any server" '[[ $rc == 2 && $(calls "POST /servers") == 0 ]] && grep -q "NOT_SET_ANYWHERE is not set" "$T/err"'
reset; B "$BURST" run --secret HCLOUD_TOKEN -- true; rc=$?
check "secret: burst's own token is never passed" '[[ $rc == 2 && $(calls "POST /servers") == 0 ]] && grep -q "never leave this machine" "$T/err"'
reset; B "$BURST" run --secret 'A-B' -- true; rc=$?
check "secret: a bad name is refused" '[[ $rc == 2 ]] && grep -q "give the NAME" "$T/err"'
reset; B X=1 "$BURST" prewarm --secret X; rc=$?
check "secret: not for prewarm" '[[ $rc == 2 && $(calls "POST /servers") == 0 ]]'
reset; B DEMO_SECRET=x SECRET_RC=1 "$BURST" run --secret DEMO_SECRET -- true; rc=$?
check "secret: if passing fails, the command does not run" '[[ $rc == 5 && $(calls "ssh while read") == 0 && $(calls "ssh cd /work") == 0 ]]'

# --user: the command runs as the unprivileged user burst, its job dir handed over first
reset; B "$BURST" run --user --dir "$T/src" --name u1 -- 'make'; rc=$?
check "user: job dir handed to burst (user created once), command via runuser" '[[ $rc == 0 ]] && grep -q "^ssh id -u burst >/dev/null 2>&1 || useradd -m -s /bin/bash burst; chmod 711 /work; chown -R burst: /work/u1$" "$T/fix/calls" && grep -q "^ssh cd /work/u1 && runuser -u burst -- bash -lc make$" "$T/fix/calls"'
check "user: the hand-over comes after the upload" '[[ $(grep -n "^rsync -az .*/work/u1/" "$T/fix/calls" | cut -d: -f1) -lt $(grep -n "chown -R burst: /work/u1" "$T/fix/calls" | cut -d: -f1) ]]'
reset; B DEMO_SECRET=v "$BURST" run --user --secret DEMO_SECRET --name u2 -- 'make'
check "user + secret: the root-only file is read as root, then the user runs the command" 'grep -q "^ssh while read -r n v; .*rm -f /dev/shm/burst-secrets/u2; cd /work/u2 && runuser -u burst -- bash -lc make$" "$T/fix/calls"'
reset; B "$BURST" run --name u3 -- 'make'
check "user: without --user nothing changes (root, no runuser)" 'grep -q "^ssh cd /work/u3 && bash -lc make$" "$T/fix/calls" && ! grep -q "useradd" "$T/fix/calls"'
reset; B "$BURST" prewarm --user; rc=$?
check "user: not for prewarm" '[[ $rc == 2 && $(calls "POST /servers") == 0 ]]'

# providers are plugins: a third one dropped into $BURST_CONFIG_DIR/providers/ works with no change to burst
mkdir -p "$T/cfgp/providers"
cat >"$T/cfgp/providers/fake.sh" <<'SH'
provider_register fake
fake_name() { echo Fake; }
fake_tokens() { echo FAKE_TOKEN; }
fake_enabled() { [[ -n "${FAKE_TOKEN:-}" ]]; }
fake_owns_id() { [[ "$1" == fk-* ]]; }
fake_owns_type() { [[ "$1" == fk:* ]]; }
fake_billing() { echo second; }
fake_currency() { echo USD; }
fake_create() {
  echo "FAKE CREATE $1 $2" >>"$FIX/calls"; printf '%s' "$UD" >"$FIX/fake.ud"
  SID=fk-1; SIP=192.0.2.201; STYPE="$1"; SLOC=zone1; PRICE=0.1; CREATED="$(date +%s)"
  jq -nc --arg t "$1" --arg c "$(date -u +%FT%T+00:00)" '[{id:"fk-1", name:"burst-fk-1", status:"running", created:$c,
    location:{name:"zone1"}, server_type:{name:$t, cores:8, prices:[{location:"zone1", price_hourly:{net:"0.1"}}]},
    public_net:{ipv4:{ip:"192.0.2.201"}}}]' >"$FIX/fake.json"
}
fake_list() { [[ -n "${FAKE_LIST_FAIL:-}" ]] && { echo nope; return 1; }; cat "$FIX/fake.json" 2>/dev/null || echo '[]'; }
fake_delete() { echo "FAKE DELETE $1" >>"$FIX/calls"; echo '[]' >"$FIX/fake.json"; }
fake_avail() { echo "Fake: fk:big 8c \$0.1/h"; }
fake_doctor() { d_ok "Fake token works"; }
fake_retire_label() { echo "FAKE RETIRE $1" >>"$FIX/calls"; }
SH
F() { B BURST_CONFIG_DIR="$T/cfgp" FAKE_TOKEN=x HCLOUD_TOKEN= "$@"; }
reset; rm -f "$T/fix/fake.json"; F "$BURST" run --type fk:big --name p1 -- true; rc=$?
check "plugin: a third provider from the config dir creates the server" '[[ $rc == 0 ]] && grep -q "^FAKE CREATE fk:big" "$T/fix/calls" && [[ $(calls "^POST /servers") == 0 ]]'
check "plugin: it gets the same user_data (template + pinned host key) and the ssh is strict" 'grep -q "^#cloud-config" "$T/fix/fake.ud" && grep -q "ed25519_private" "$T/fix/fake.ud" && grep "192.0.2.201" "$T/fix/sshargs" | grep -q "StrictHostKeyChecking=yes"'
check "plugin: per-second billing → deleted once idle; the step and ledger carry its name and currency" 'grep -q "^FAKE DELETE fk-1" "$T/fix/calls" && jq -e "select(.step==\"p1\") | .provider==\"Fake\" and .currency==\"USD\" and .billing==\"per-second\"" "$S/steps.jsonl" >/dev/null && grep -q "fk-1.*USD$" "$S/ledger.tsv"'
reset; rm -f "$T/fix/fake.json"; F "$BURST" run --type fk:big --keep --name p2 -- true; F "$BURST" ls >"$T/out"
check "plugin: burst ls lists its servers" 'grep -q "^fk-1	burst-fk-1	fk:big	zone1	192.0.2.201" "$T/out"'
F "$BURST" rm fk-1
check "plugin: burst rm deletes through it" 'grep -q "^FAKE DELETE fk-1" "$T/fix/calls" && [[ ! -e "$S/pool/fk-1" ]]'
reset; F "$BURST" avail >"$T/out"; F REAPER=cron "$BURST" doctor >"$T/out2"
check "plugin: avail and doctor include it, and say which others have no token" 'grep -q "^Fake: fk:big" "$T/out" && grep -q "(Hetzner: no HCLOUD_TOKEN)" "$T/out" && grep -q "^ok    Fake token works" "$T/out2" && grep -q "Hetzner: no HCLOUD_TOKEN (skipped)" "$T/out2"'
printf 'FAKE_TOKEN=from-file\n' >"$T/cfgp/env"; chmod 600 "$T/cfgp/env"
reset; rm -f "$T/fix/fake.json"; B BURST_CONFIG_DIR="$T/cfgp" BURST_ENV_FILE="$T/cfgp/env" HCLOUD_TOKEN= "$BURST" run --type fk:big --name p3 -- true; rc=$?
check "plugin: its token is read from the config file like the built-in ones" '[[ $rc == 0 ]] && grep -q "^FAKE CREATE" "$T/fix/calls"'
rm -f "$T/cfgp/env"
reset; F FAKE_TOKEN=x "$BURST" run --secret FAKE_TOKEN -- true; rc=$?
check "plugin: its token can never be passed with --secret" '[[ $rc == 2 ]] && grep -q "never leave this machine" "$T/err"'
reset; rm -f "$T/fix/fake.json"; pool fk-9 fk:big 3; mv "$S/pool/fk-9" "$S/pool/fk-9.x"; sed "s/^fk-9 192.0.2.fk-9/fk-9 192.0.2.209/" "$S/pool/fk-9.x" >"$S/pool/fk-9"; rm "$S/pool/fk-9.x"
F HCLOUD_TOKEN=test FAKE_LIST_FAIL=1 "$BURST" reap; rc=$?
check "plugin: its list failing is 'unknown': the pool record stays, nothing deleted" '[[ $rc == 0 && -f "$S/pool/fk-9" ]] && ! grep -q "FAKE DELETE" "$T/fix/calls"'
reset; F "$BURST" run --type zz:huge -- true; rc=$?
check "plugin: a type no provider owns is skipped, nothing created" '[[ $rc == 2 ]] && grep -q "zz:huge: no provider for this type" "$T/err"'

# Hetzner: our key found by fingerprint under an older label is reused, not uploaded again
reset; mkdir -p "$S"; ssh-keygen -q -t ed25519 -N '' -f "$S/burst_key"
jq -nc --arg k "$(cat "$S/burst_key.pub")" '{ssh_keys:[{id:3, name:"burst-oldlabel", public_key:$k}]}' >"$T/fix/keys.json"
B "$BURST" run --name hk2 -- true; rc=$?
check "hetzner key: found by fingerprint under an old name → reused, not uploaded" '[[ $rc == 0 && $(calls "POST /ssh_keys") == 0 ]] && grep -q "^GET /ssh_keys?fingerprint=" "$T/fix/calls" && grep -q "^POST /servers .*\"ssh_keys\":\[\"burst-oldlabel\"\]" "$T/fix/calls"'

# retire-label OLD
reset; api_lists "42:cx53:10"; B "$BURST" retire-label oldbox; rc=$?
check "retire-label: refused while a server still carries the old label" '[[ $rc == 2 ]] && grep -q "still carry label oldbox" "$T/err" && ! grep -q "^DELETE /firewalls" "$T/fix/calls"'
reset; echo '{"firewalls":[{"id":12,"name":"burst-oldbox"}]}' >"$T/fix/hzfw.json"; echo '{"ssh_keys":[{"id":3,"name":"burst-oldbox"}]}' >"$T/fix/keys.json"
F HCLOUD_TOKEN=test "$BURST" retire-label oldbox; rc=$?
check "retire-label: deletes the old firewall and key on every enabled provider" '[[ $rc == 0 ]] && grep -q "^GET /servers?label_selector=burst%3D1,owner%3Doldbox " "$T/fix/calls" && grep -q "^DELETE /firewalls/12" "$T/fix/calls" && grep -q "^DELETE /ssh_keys/3" "$T/fix/calls" && grep -q "^FAKE RETIRE oldbox" "$T/fix/calls"'
reset; B "$BURST" retire-label testbox; rc=$?
check "retire-label: the label in use is refused" '[[ $rc == 2 ]] && grep -q "is the label in use" "$T/err"'
reset; F FAKE_LIST_FAIL=1 HCLOUD_TOKEN=test "$BURST" retire-label oldbox; rc=$?
check "retire-label: a provider list that did not answer → refused" '[[ $rc == 2 ]] && grep -q "did not answer" "$T/err" && ! grep -q "FAKE RETIRE" "$T/fix/calls"'

# every built-in provider implements the whole contract (providers/README.md)
for pf in "$HERE"/../providers/*.sh; do
  pn="$(basename "$pf" .sh)"; missing=""
  for fn in name tokens enabled owns_type owns_id billing currency create list delete avail doctor retire_label; do
    bash -c 'provider_register() { :; }; . "$1"; declare -F "$2" >/dev/null' _ "$pf" "${pn}_$fn" || missing+=" $fn"
  done
  check "contract: providers/$pn.sh defines every function" '[[ -z "$missing" ]] || { echo "  missing:$missing"; false; }'
  check "contract: providers/$pn.sh registers itself under its file name" 'grep -q "^provider_register $pn$" "$pf"'
done

# live status: a running note while the step runs, samples copied during it
reset; rm -f "$T/fix/"*.json.bak; mkdir -p "$T/jobl"; B BURST_RECORD_DIR="$T/jobl" "$BURST" run --name live1 -- 'make'; rc=$?
check "live: while the command runs, running/<name>.json says phase running, with step, server, t0, job, reason, pid" '[[ $rc == 0 ]] && jq -e ".step==\"live1\" and .phase==\"running\" and .server==\"77\" and (.t0|type)==\"number\" and .job==\"jobl\" and (.reason|startswith(\"new server\")) and (.pid|type)==\"number\" and .prewarm==false" "$T/fix/live1.json" >/dev/null'
check "live: the note is gone once the step is done" '[[ ! -e "$S/running/live1.json" ]]'
reset; B BURST_SAMPLE_EVERY=1 "$BURST" run --name live2 -- 'make'; rc=$?
check "live: with BURST_SAMPLE_EVERY the samples are copied during the step too, not only at the end" '[[ $rc == 0 && $(grep -c "^rsync .*samples.tsv" "$T/fix/calls") -ge 2 ]]'
reset; B "$BURST" run --name live3 -- 'make'
check "live: BURST_SAMPLE_EVERY=0 → samples copied once, at the end" '[[ $(grep -c "^rsync .*samples.tsv" "$T/fix/calls") == 1 ]]'

# must stay last: covers every burst call above
check "journal: no burst log line of this run got past the logger stub" '[[ ! -s "$T/real-logger" ]] || { sed "s/^/  real logger: /" "$T/real-logger" | head -5; false; }'

echo "$pass passed, $fail failed (with prewarm/record)"
(( fail == 0 ))
