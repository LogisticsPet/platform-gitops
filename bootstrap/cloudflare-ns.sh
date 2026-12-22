#!/usr/bin/env bash
# Usage: cloudflare-ns.sh <domain> [nameserver...]
#        cloudflare-ns.sh --check   (only checks the stored token)
# Replaces the NS records of <domain> in the ROOT_DOMAIN zone.
# With no nameservers it only removes them.
# The API token is read from AWS Secrets Manager (logistics/cloudflare/api-token).
set -euo pipefail

: "${ROOT_DOMAIN:?}"
domain=$1
shift

token=$(aws secretsmanager get-secret-value --secret-id logistics/cloudflare/api-token \
  --query SecretString --output text)
# Catches a key/value (JSON) secret. It also keeps a multi-line value away from
# add-mask, which would only mask its first line.
if [[ ! $token =~ ^[A-Za-z0-9_-]+$ ]]; then
  echo "logistics/cloudflare/api-token must hold only the token, stored as plaintext" >&2
  exit 1
fi
[[ ${GITHUB_ACTIONS:-} != true ]] || echo "::add-mask::$token"
[[ $domain != --check ]] || exit 0

api=https://api.cloudflare.com/client/v4
cf() {
  # The header goes through stdin so that the token is not in the process list.
  printf 'Authorization: Bearer %s\n' "$token" |
    curl -fsS -H @- -H 'Content-Type: application/json' "$@"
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
