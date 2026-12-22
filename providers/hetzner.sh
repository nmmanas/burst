# providers/hetzner.sh - Hetzner Cloud for burst. Sourced by burst; see providers/README.md for the contract.
# Types are Hetzner names with no prefix (cx53, cpx42); server ids are Hetzner's numeric ids.
# Billing: per started hour, prices net in EUR and per location.
# shellcheck shell=bash
# Globals such as OWNER, KEY, UD, SRC_IP and SKIPS come from burst, which sources this file, and
# _create's outputs (SID SIP STYPE SLOC PRICE CREATED) are read there:
# shellcheck disable=SC2154,SC2034
provider_register hetzner

HCLOUD_API="${HCLOUD_API:-https://api.hetzner.cloud/v1}"
HZ_FW=""

hetzner_name()     { echo Hetzner; }
hetzner_tokens()   { echo HCLOUD_TOKEN; }
hetzner_enabled()  { [[ -n "${HCLOUD_TOKEN:-}" ]]; }
hetzner_owns_id()  { [[ "$1" =~ ^[0-9]+$ ]]; }
hetzner_owns_type() { [[ "$1" != *:* ]]; }
hetzner_billing()  { echo hour; }
hetzner_currency() { echo EUR; }

# hetzner_api METHOD PATH [JSON] -> body on stdout; returns 1 on HTTP >= 400 (body still printed)
hetzner_api() {
  local method="$1" path="$2" data="${3:-}" out code
  out="$(mktemp)"
  if [[ -n "$data" ]]; then
    code="$(curl -sS -o "$out" -w '%{http_code}' -X "$method" -H "Authorization: Bearer $HCLOUD_TOKEN" \
      -H 'Content-Type: application/json' --data "$data" "$HCLOUD_API$path")" || code=000
  else
    code="$(curl -sS -o "$out" -w '%{http_code}' -X "$method" -H "Authorization: Bearer $HCLOUD_TOKEN" \
      "$HCLOUD_API$path")" || code=000
  fi
  cat "$out"; rm -f "$out"
  [[ "$code" =~ ^[23] ]]
}

# hetzner_key -> the name of our ssh key on Hetzner, registering it if needed. Found by fingerprint
# first, so a key registered under an older label is reused (Hetzner refuses the same key twice).
hetzner_key() {
  local fp body name
  fp="$(ssh-keygen -l -E md5 -f "$KEY.pub" | awk '{print $2}')"; fp="${fp#MD5:}"
  body="$(hetzner_api GET "/ssh_keys?fingerprint=$fp")" || die "ssh_keys lookup failed: $body"
  if [[ "$(jq '.ssh_keys | length' <<<"$body")" == 0 ]]; then
    body="$(hetzner_api GET "/ssh_keys?name=$KEY_NAME")" || die "ssh_keys lookup failed: $body"
  fi
  if [[ "$(jq '.ssh_keys | length' <<<"$body")" == 0 ]]; then
    hetzner_api POST /ssh_keys "$(jq -nc --arg n "$KEY_NAME" --arg k "$(cat "$KEY.pub")" \
      '{name:$n, public_key:$k, labels:{burst:"1"}}')" >/dev/null || die "ssh key upload failed"
    log "registered ssh key $KEY_NAME with Hetzner"; echo "$KEY_NAME"; return 0
  fi
  [[ "$(jq -r '.ssh_keys[0].public_key' <<<"$body" | awk '{print $2}')" == "$(awk '{print $2}' "$KEY.pub")" ]] \
    || die "Hetzner key $KEY_NAME does not match $KEY.pub; delete it in the console (Security → SSH keys) and rerun"
  jq -r '.ssh_keys[0].name' <<<"$body"
}

# hetzner_fw -> firewall id: burst-<label>, SSH from your public IPv4 only, everything else in dropped.
hetzner_fw() {
  src_ip >/dev/null || return 1
  local rules body id
  rules="$(jq -nc --arg ip "$SRC_IP/32" '[{direction:"in", protocol:"tcp", port:"22", source_ips:[$ip],
    description:"ssh from the burst box"}]')"
  body="$(hetzner_api GET "/firewalls?name=burst-$OWNER")" || { log "firewall lookup failed: $body"; return 1; }
  id="$(jq -r '.firewalls[0].id // empty' <<<"$body")"
  if [[ -z "$id" ]]; then
    body="$(hetzner_api POST /firewalls "$(jq -nc --arg n "burst-$OWNER" --arg o "$OWNER" --argjson r "$rules" \
      '{name:$n, labels:{burst:"1"}, rules:$r,
        apply_to:[{type:"label_selector", label_selector:{selector:"burst=1,owner=\($o)"}}]}')")" \
      || { log "firewall create failed: $body"; return 1; }
    id="$(jq -r .firewall.id <<<"$body")"; log "created Hetzner firewall burst-$OWNER ($id): ssh from $SRC_IP only"
  elif [[ "$(jq -c '[.firewalls[0].rules[] | {direction, protocol, port, source_ips}]' <<<"$body")" != \
          "$(jq -c '[.[] | {direction, protocol, port, source_ips}]' <<<"$rules")" ]]; then
    hetzner_api POST "/firewalls/$id/actions/set_rules" "$(jq -nc --argjson r "$rules" '{rules:$r}')" >/dev/null \
      || { log "firewall rule update failed"; return 1; }
    log "updated Hetzner firewall burst-$OWNER: ssh from $SRC_IP only"
  fi
  echo "$id"
}

# hetzner_create TYPE [LOC] — LOC first, then every location cheapest first, skipping those out of stock.
hetzner_create() {
  local type="$1" loc="$2" body types_json avail l name keyname
  body="$(hetzner_api GET "/server_types?name=$type")" || die "server type lookup failed: $body"
  [[ "$(jq '.server_types | length' <<<"$body")" != 0 ]] || die "unknown server type $type"
  types_json="$body"
  avail=" $(jq -r '[.server_types[0].locations[]? | select(.available) | .name] | join(" ")' <<<"$types_json") "
  [[ -n "${avail// /}" ]] || { skip "$type: out of stock everywhere"; return 1; }
  # Prices differ by location (e.g. cpx42: €0.111 in hel1, €0.131 in nbg1), so the cheapest goes
  # first; an explicit --location goes ahead of that.
  local -a locs=()
  for l in $loc $(jq -r '[.server_types[0].prices[] | {l: .location, p: (.price_hourly.net|tonumber)}]
      | sort_by(.p) | .[].l' <<<"$types_json"); do
    [[ " ${locs[*]} " == *" $l "* ]] || locs+=("$l")
  done
  keyname="$(hetzner_key)" || return 1
  name="burst-$(date -u +%Y%m%d-%H%M%S)-$RANDOM"
  [[ -n "$HZ_FW" ]] || HZ_FW="$(hetzner_fw)" || { HZ_FW=""; skip "$type: no Hetzner firewall, not creating"; return 1; }
  for l in "${locs[@]}"; do
    [[ "$avail" == *" $l "* ]] || { log "$type: no capacity in $l"; continue; }
    PRICE="$(jq -r --arg l "$l" '.server_types[0].prices[] | select(.location==$l) | .price_hourly.net' <<<"$types_json")"
    [[ -n "$PRICE" ]] || { log "$type not offered in $l"; continue; }
    awk -v p="$PRICE" -v m="$MAX_EUR_H" 'BEGIN{exit !(p+0 <= m+0)}' \
      || die "$type costs €$PRICE/h net in $l, over BURST_MAX_EUR_H=$MAX_EUR_H"
    body="$(hetzner_api POST /servers "$(jq -nc --arg n "$name" --arg t "$type" --arg l "$l" --arg k "$keyname" --arg o "$OWNER" \
      --arg ud "$UD" --argjson fw "$HZ_FW" \
      '{name:$n, server_type:$t, image:"ubuntu-24.04", location:$l, ssh_keys:[$k], start_after_create:true,
        labels:{burst:"1", owner:$o}, public_net:{enable_ipv4:true, enable_ipv6:false},
        user_data:$ud, firewalls:[{firewall:$fw}]}')")" && {
      SID="$(jq -r .server.id <<<"$body")"; SIP="$(jq -r .server.public_net.ipv4.ip <<<"$body")"
      STYPE="$type"; SLOC="$l"; CREATED="$(date +%s)"; return 0; }
    skip "$type: create in $l failed: $(jq -r '.error.code // empty' <<<"$body" 2>/dev/null)"
  done
  return 1
}

# hetzner_list -> this label's servers as a JSON array in burst's shape (Hetzner's own, ids as strings)
hetzner_list() {
  local h
  h="$(hetzner_api GET "/servers?label_selector=burst%3D1,owner%3D$OWNER")" || { echo "$h"; return 1; }
  jq -c '[.servers[] | .id |= tostring]' <<<"$h"
}

hetzner_delete() { hetzner_api DELETE "/servers/$1"; }

hetzner_avail() {
  local types
  echo "Hetzner (billed per started hour; price per location):"
  types="$(hetzner_api GET '/server_types?per_page=100')" || die "server type list failed: $types"
  jq -r '.server_types[] | select(.deprecation == null) | . as $t
    | .locations[]? | select(.available) | .name as $l
    | ($t.prices[] | select(.location==$l) | .price_hourly.net | tonumber) as $p
    | "\($p*10000|round/10000)\t\($t.name)\t\($t.cores)c\t\($t.memory|floor)GB\t\($l)"' \
    <<<"$types" | sort -n | awk -F'\t' '{printf "%-7s %-5s %-4s %-6s €%s/h\n", $2, $3, $4, $5, $1}'
}

hetzner_doctor() {
  local body
  if body="$(hetzner_api GET /ssh_keys?per_page=1)"; then d_ok "Hetzner token works (project-scoped: use a project only for burst)"
  else d_fail "Hetzner token rejected: $(jq -r '.error.message // empty' <<<"$body" 2>/dev/null)"; fi
}

# hetzner_retire_label OLD — delete the firewall burst-OLD and an ssh key named burst-OLD
hetzner_retire_label() {
  local body id
  body="$(hetzner_api GET "/firewalls?name=burst-$1")" || { log "Hetzner firewall lookup failed"; return 1; }
  for id in $(jq -r '.firewalls[].id' <<<"$body"); do
    hetzner_api DELETE "/firewalls/$id" >/dev/null && log "Hetzner: deleted firewall burst-$1 ($id)" \
      || { log "Hetzner: could not delete firewall burst-$1 ($id)"; return 1; }
  done
  body="$(hetzner_api GET "/ssh_keys?name=burst-$1")" || { log "Hetzner key lookup failed"; return 1; }
  for id in $(jq -r '.ssh_keys[].id' <<<"$body"); do
    hetzner_api DELETE "/ssh_keys/$id" >/dev/null && log "Hetzner: deleted ssh key burst-$1 ($id)" \
      || { log "Hetzner: could not delete ssh key burst-$1 ($id)"; return 1; }
  done
}
