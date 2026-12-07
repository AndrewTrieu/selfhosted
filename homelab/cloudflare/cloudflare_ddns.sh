#!/usr/bin/env bash
set -euo pipefail

########################
# CONFIGURATION
########################

CF_API_TOKEN="your_cloudflare_api_token_here"
DOMAIN="example.com"

# Cloudflare PROXIED = true (orange cloud)
PROXIED_ON=(
  "@"
  "vault"
  "2fa"
  "cloud"
  "git"
  "xui"
  "dns"
  "flights"
  "home"
  "notes"
  "resume"
)

# Cloudflare PROXIED = false (DNS only)
PROXIED_OFF=(
  "wg"
  "reality"
)

TTL=600
CF_API="https://api.cloudflare.com/client/v4"

# =================
# Cloudflare API call. The token goes to curl on stdin, not on its command
# line, so it never shows up in `ps`.
# =================
cf() {
  printf 'header = "Authorization: Bearer %s"\n' "$CF_API_TOKEN" |
    curl -fsS --max-time 20 --config - -H "Content-Type: application/json" "$@"
}

# =================
# Resolve public IP
# =================
# Ask Cloudflare by IP literal first: no DNS lookup, so a filtering or broken
# local resolver can't stop the update.
get_public_ip() {
  local ip host
  for host in 1.1.1.1 1.0.0.1; do
    ip="$(curl -4 -fsS --max-time 10 "https://$host/cdn-cgi/trace" | sed -n 's/^ip=//p')" || ip=""
    if [[ "$ip" =~ ^([0-9]{1,3}\.){3}[0-9]{1,3}$ ]]; then echo "$ip"; return 0; fi
    echo "WARN: $host/cdn-cgi/trace gave no IPv4 address" >&2
  done
  ip="$(curl -4 -fsS --max-time 10 https://api.ipify.org)" || ip=""
  if [[ "$ip" =~ ^([0-9]{1,3}\.){3}[0-9]{1,3}$ ]]; then echo "$ip"; return 0; fi
  echo "ERROR: Could not determine public IP from any source" >&2
  return 1
}
if ! IP="$(get_public_ip)"; then
  exit 1
fi
echo "INFO: Current IP: $IP"

# =================
# Resolve Zone ID
# =================
ZONE_ID="$(cf "$CF_API/zones?name=$DOMAIN" | jq -r '.result[0].id')"

if [[ -z "$ZONE_ID" || "$ZONE_ID" == "null" ]]; then
  echo "ERROR: Failed to resolve Zone ID"
  exit 1
fi

echo "SUCCESS: Zone ID resolved"

# =================
# Create a record, or update it only when its IP or proxy setting is wrong.
# Returns non-zero on failure, so the caller can carry on with the rest.
# =================
update_record() {
  local SUB="$1"
  local PROXIED="$2"
  local NAME RECORD FIELDS RECORD_ID CONTENT CUR_PROXIED

  if [[ "$SUB" == "@" ]]; then
    NAME="$DOMAIN"
  else
    NAME="$SUB.$DOMAIN"
  fi

  # set -e is off inside a function called with ||, so every step checks itself.
  # A failed lookup must stop here: an empty RECORD_ID would create a duplicate.
  RECORD="$(cf "$CF_API/zones/$ZONE_ID/dns_records?type=A&name=$NAME")" || return 1
  # "-" marks a missing field: read collapses empty ones, which would shift the values.
  # proxied is tested against null, not with //, because // also replaces false.
  FIELDS="$(jq -er 'if .success == true then .result | (.[0] // {}) | [(.id // "-"), (.content // "-"), (if .proxied == null then "-" else (.proxied | tostring) end)] | join(" ") else error("API error") end' <<<"$RECORD")" || return 1
  read -r RECORD_ID CONTENT CUR_PROXIED <<<"$FIELDS"

  if [[ "$RECORD_ID" == "-" ]]; then
    echo "INFO: Creating $NAME (proxied=$PROXIED)"
    cf -X POST "$CF_API/zones/$ZONE_ID/dns_records" \
      -d "{\"type\":\"A\",\"name\":\"$NAME\",\"content\":\"$IP\",\"ttl\":$TTL,\"proxied\":$PROXIED}" \
      >/dev/null || return 1
  elif [[ "$CONTENT" != "$IP" || "$CUR_PROXIED" != "$PROXIED" ]]; then
    echo "INFO: Updating $NAME ($CONTENT -> $IP, proxied=$PROXIED)"
    # PATCH changes only these fields and keeps the record's comment and tags.
    cf -X PATCH "$CF_API/zones/$ZONE_ID/dns_records/$RECORD_ID" \
      -d "{\"content\":\"$IP\",\"ttl\":$TTL,\"proxied\":$PROXIED}" \
      >/dev/null || return 1
  else
    echo "INFO: $NAME is up to date"
  fi
}

# =================
# Update every record; one failure doesn't stop the others.
# =================
FAILED=()
for SUB in "${PROXIED_ON[@]}"; do
  update_record "$SUB" true || FAILED+=("$SUB")
done
for SUB in "${PROXIED_OFF[@]}"; do
  update_record "$SUB" false || FAILED+=("$SUB")
done

if ((${#FAILED[@]})); then
  echo "ERROR: Failed to update: ${FAILED[*]}"
  exit 1
fi

echo "SUCCESS: DNS update complete"
exit 0
