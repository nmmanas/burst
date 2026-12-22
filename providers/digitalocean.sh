# providers/digitalocean.sh - DigitalOcean for burst. Sourced by burst; see providers/README.md for the contract.
# Types are written do:<size slug> (do:s-8vcpu-16gb); server ids are stored as do-<droplet id>.
# Billing: per second (60 s minimum), USD, the same price in every region.
# shellcheck shell=bash
# Globals such as OWNER, KEY, UD, SRC_IP and SKIPS come from burst, which sources this file, and
# _create's outputs (SID SIP STYPE SLOC PRICE CREATED) are read there:
# shellcheck disable=SC2154,SC2034
provider_register digitalocean

DO_API="${DO_API:-https://api.digitalocean.com/v2}"
read -r -a DO_REGIONS <<<"${BURST_DO_REGIONS:-fra1 ams3 lon1}"   # tried first, then any region offering the size
DO_IP_WAIT_S="${BURST_DO_IP_WAIT_S:-180}"
DO_FW=""

digitalocean_name()      { echo DigitalOcean; }
digitalocean_tokens()    { echo DO_TOKEN; }
digitalocean_enabled()   { [[ -n "${DO_TOKEN:-}" ]]; }
digitalocean_owns_id()   { [[ "$1" =~ ^do-[0-9]+$ ]]; }
digitalocean_owns_type() { [[ "$1" == do:* ]]; }
digitalocean_billing()   { echo second; }
digitalocean_currency()  { echo USD; }

# do_api METHOD PATH [JSON] -> body on stdout; returns 1 on HTTP >= 400 (body still printed)
do_api() {
  [[ -n "${DO_TOKEN:-}" ]] || { echo '{"message":"no DO_TOKEN"}'; return 1; }
  local method="$1" path="$2" data="${3:-}" out code
  out="$(mktemp)"
  if [[ -n "$data" ]]; then
    code="$(curl -sS -o "$out" -w '%{http_code}' -X "$method" -H "Authorization: Bearer $DO_TOKEN" \
      -H 'Content-Type: application/json' --data "$data" "$DO_API$path")" || code=000
  else
    code="$(curl -sS -o "$out" -w '%{http_code}' -X "$method" -H "Authorization: Bearer $DO_TOKEN" \
      "$DO_API$path")" || code=000
  fi
  cat "$out"; rm -f "$out"
  [[ "$code" =~ ^[23] ]]
}

# digitalocean_fw -> firewall id: burst-<label>, applied by the burst-owner-<label> tag; SSH in from
# your public IPv4 only, all out. Needs the token's firewall:create/read/update scopes.
digitalocean_fw() {
  src_ip >/dev/null || return 1
  local want body id tag="burst-owner-$OWNER"
  do_api POST /tags "$(jq -nc --arg t "$tag" '{name:$t}')" >/dev/null || true   # exists already = fine
  want="$(jq -nc --arg n "burst-$OWNER" --arg ip "$SRC_IP/32" --arg t "$tag" '{name:$n,
    inbound_rules:[{protocol:"tcp", ports:"22", sources:{addresses:[$ip]}}],
    outbound_rules:[{protocol:"tcp", ports:"all", destinations:{addresses:["0.0.0.0/0","::/0"]}},
                    {protocol:"udp", ports:"all", destinations:{addresses:["0.0.0.0/0","::/0"]}},
                    {protocol:"icmp", destinations:{addresses:["0.0.0.0/0","::/0"]}}],
    tags:[$t]}')"
  body="$(do_api GET '/firewalls?per_page=200')" || { log "DigitalOcean firewall list failed: $(jq -r '.message // empty' <<<"$body" 2>/dev/null)"; return 1; }
  id="$(jq -r --arg n "burst-$OWNER" '.firewalls[] | select(.name == $n) | .id' <<<"$body" | head -1)"
  if [[ -z "$id" ]]; then
    body="$(do_api POST /firewalls "$want")" \
      || { log "DigitalOcean firewall create failed: $(jq -r '.message // empty' <<<"$body" 2>/dev/null)"; return 1; }
    id="$(jq -r .firewall.id <<<"$body")"; log "created DigitalOcean firewall burst-$OWNER ($id): ssh from $SRC_IP only"
  elif [[ "$(jq -r --arg n "burst-$OWNER" '.firewalls[] | select(.name == $n) | .inbound_rules[0].sources.addresses[0]' <<<"$body")" != "$SRC_IP/32" ]]; then
    do_api PUT "/firewalls/$id" "$want" >/dev/null || { log "DigitalOcean firewall update failed"; return 1; }
    log "updated DigitalOcean firewall burst-$OWNER: ssh from $SRC_IP only"
  fi
  echo "$id"
}

# digitalocean_key -> our ssh key's fingerprint, registering the key if DigitalOcean lacks it
digitalocean_key() {
  local fp body
  fp="$(ssh-keygen -l -E md5 -f "$KEY.pub" | awk '{print $2}')"; fp="${fp#MD5:}"
  [[ -n "$fp" ]] || die "cannot fingerprint $KEY.pub"
  if ! do_api GET "/account/keys/$fp" >/dev/null; then
    body="$(do_api POST /account/keys "$(jq -nc --arg n "$KEY_NAME" --arg k "$(cat "$KEY.pub")" '{name:$n, public_key:$k}')")" \
      || die "DigitalOcean ssh key upload failed: $body"
    log "registered ssh key $KEY_NAME with DigitalOcean"
  fi
  echo "$fp"
}

# digitalocean_create do:SLUG [REGION] — REGION, then DO_REGIONS, then any region offering the size.
# Returns 1 without a placement; dies on a size over BURST_MAX_USD_H.
digitalocean_create() {
  local slug="${1#do:}" loc="$2" sizes size price fp l body id ip waited
  sizes="$(do_api GET '/sizes?per_page=200')" || { log "do:$slug: size list failed: $sizes"; SKIPS+=("do:$slug: size list failed"); return 1; }
  size="$(jq -c --arg s "$slug" '.sizes[] | select(.slug == $s)' <<<"$sizes")"
  [[ -n "$size" ]] || { skip "do:$slug: no such size"; return 1; }
  [[ "$(jq -r .available <<<"$size")" == true ]] || { skip "do:$slug: not available"; return 1; }
  price="$(jq -r '.price_hourly' <<<"$size")"
  awk -v p="$price" -v m="$MAX_USD_H" 'BEGIN{exit !(p+0 <= m+0)}' \
    || die "do:$slug costs \$$price/h, over BURST_MAX_USD_H=$MAX_USD_H"
  local avail; avail=" $(jq -r '.regions | join(" ")' <<<"$size") "
  local -a regs=()
  for l in $loc "${DO_REGIONS[@]}" $avail; do [[ " ${regs[*]} " == *" $l "* ]] || regs+=("$l"); done
  fp="$(digitalocean_key)" || return 1
  [[ -n "$DO_FW" ]] || DO_FW="$(digitalocean_fw)" || { DO_FW=""; skip "do:$slug: no DigitalOcean firewall, not creating"; return 1; }
  for l in "${regs[@]}"; do
    [[ "$avail" == *" $l "* ]] || { log "do:$slug: not offered in $l"; continue; }
    body="$(do_api POST /droplets "$(jq -nc --arg n "burst-$(date -u +%Y%m%d-%H%M%S)-$RANDOM" --arg r "$l" \
      --arg s "$slug" --arg k "$fp" --arg o "burst-owner-$OWNER" --arg ud "$UD" \
      '{name:$n, region:$r, size:$s, image:"ubuntu-24-04-x64", ssh_keys:[$k], tags:["burst", $o], user_data:$ud}')")" \
      || { skip "do:$slug: create in $l failed: $(jq -r '.message // empty' <<<"$body" 2>/dev/null)"; continue; }
    id="$(jq -r .droplet.id <<<"$body")"; CREATED="$(date +%s)"
    waited=0; ip=""
    while (( waited < DO_IP_WAIT_S )); do   # the public IP arrives after create
      ip="$(do_api GET "/droplets/$id" | jq -r '[.droplet.networks.v4[]? | select(.type=="public") | .ip_address][0] // empty')"
      [[ -n "$ip" ]] && break
      sleep 3; waited=$((waited + 3))
    done
    if [[ -z "$ip" ]]; then
      skip "do:$slug: droplet $id got no IP in ${DO_IP_WAIT_S}s; deleting it"
      do_api DELETE "/droplets/$id" >/dev/null || log "DELETE droplet $id FAILED (burst reap retries)"
      continue
    fi
    SID="do-$id"; SIP="$ip"; STYPE="do:$slug"; SLOC="$l"; PRICE="$price"
    return 0
  done
  return 1
}

# digitalocean_list -> this label's droplets as a JSON array in burst's (Hetzner-like) shape
digitalocean_list() {
  local d
  d="$(do_api GET "/droplets?tag_name=burst-owner-$OWNER&per_page=200")" || { echo "$d"; return 1; }
  jq -c '[.droplets[] | {id: "do-\(.id)", name, created: .created_at,
      status: (if .status == "active" then "running" elif .status == "new" then "initializing" else .status end),
      location: {name: .region.slug},
      server_type: {name: "do:\(.size_slug)", cores: .vcpus,
        prices: [{location: .region.slug, price_hourly: {net: (.size.price_hourly | tostring)}}]},
      public_net: {ipv4: {ip: ([.networks.v4[]? | select(.type == "public") | .ip_address][0])}}}]' <<<"$d"
}

digitalocean_delete() { do_api DELETE "/droplets/${1#do-}"; }

digitalocean_avail() {
  local sizes acct
  sizes="$(do_api GET '/sizes?per_page=200')" || die "DigitalOcean size list failed: $sizes"
  if acct="$(do_api GET /account)"; then
    echo "DigitalOcean account: droplet limit $(jq -r .account.droplet_limit <<<"$acct"), status $(jq -r .account.status <<<"$acct")"
  else
    echo "DigitalOcean account: droplet limit unknown ($(jq -r '.message // .id // "no answer"' <<<"$acct" 2>/dev/null); the token needs account:read)"
  fi
  echo "DigitalOcean (per-second billing; same price in every region; 4+ vCPU):"
  jq -r '.sizes[] | select(.available and .vcpus >= 4)
    | "\(.price_hourly)\tdo:\(.slug)\t\(.vcpus)c\t\(.memory/1024|floor)GB\t\(.regions|join(","))"' <<<"$sizes" \
    | sort -n | awk -F'\t' '{printf "%-22s %-4s %-6s $%s/h  %s\n", $2, $3, $4, $1, $5}'
}

digitalocean_doctor() {
  local scope body bad=0
  for scope in "/account account:read" "/sizes?per_page=1 sizes:read" "/droplets?per_page=1 droplet:read" "/firewalls?per_page=1 firewall:read" "/account/keys?per_page=1 ssh_key:read" "/tags?per_page=1 tag:read"; do
    body="$(do_api GET "${scope% *}")" || { d_fail "DigitalOcean token cannot ${scope#* } ($(jq -r '.message // empty' <<<"$body" 2>/dev/null))"; bad=1; }
  done
  (( bad )) || d_ok "DigitalOcean token reads account, sizes, droplets, firewalls, keys, tags (write scopes are proven on the first run)"
}

# digitalocean_retire_label OLD — delete the firewall burst-OLD, the tag burst-owner-OLD and an ssh key named burst-OLD
digitalocean_retire_label() {
  local body id
  body="$(do_api GET '/firewalls?per_page=200')" || { log "DigitalOcean firewall list failed"; return 1; }
  for id in $(jq -r --arg n "burst-$1" '.firewalls[] | select(.name == $n) | .id' <<<"$body"); do
    do_api DELETE "/firewalls/$id" >/dev/null && log "DigitalOcean: deleted firewall burst-$1 ($id)" \
      || { log "DigitalOcean: could not delete firewall burst-$1 ($id)"; return 1; }
  done
  do_api DELETE "/tags/burst-owner-$1" >/dev/null && log "DigitalOcean: deleted tag burst-owner-$1"
  body="$(do_api GET '/account/keys?per_page=200')" || { log "DigitalOcean key list failed"; return 1; }
  for id in $(jq -r --arg n "burst-$1" '.ssh_keys[] | select(.name == $n) | .id' <<<"$body"); do
    do_api DELETE "/account/keys/$id" >/dev/null && log "DigitalOcean: deleted ssh key burst-$1 ($id)" \
      || { log "DigitalOcean: could not delete ssh key burst-$1 ($id)"; return 1; }
  done
  return 0
}
