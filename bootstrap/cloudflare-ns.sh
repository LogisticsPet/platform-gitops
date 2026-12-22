#!/usr/bin/env bash
# Usage: cloudflare-ns.sh <domain> [nameserver...]
# Replaces the NS records of <domain> in the ROOT_DOMAIN zone.
# With no nameservers it only removes them.
set -euo pipefail

: "${ROOT_DOMAIN:?}" "${CLOUDFLARE_API_TOKEN:?}"
domain=$1
shift

api=https://api.cloudflare.com/client/v4
cf() {
  curl -fsS -H "Authorization: Bearer $CLOUDFLARE_API_TOKEN" -H 'Content-Type: application/json' "$@"
}

zone=$(cf "$api/zones?name=$ROOT_DOMAIN" | jq -er '.result[0].id')

existing=$(cf "$api/zones/$zone/dns_records?type=NS&name=$domain" | jq -r '.result[].id')
for id in $existing; do
  cf -X DELETE "$api/zones/$zone/dns_records/$id" >/dev/null
done

# Short TTL: every rebuild of the hosted zone gets new nameservers.
for ns in "$@"; do
  record=$(jq -n --arg name "$domain" --arg content "$ns" '{type: "NS", name: $name, content: $content, ttl: 300}')
  cf -X POST "$api/zones/$zone/dns_records" --data "$record" >/dev/null
done
