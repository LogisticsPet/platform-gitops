#!/usr/bin/env bash
# Creates the core platform: CloudFormation seed, DNS delegation, Flux.
# Flux and Crossplane do the rest. Safe to run again.
# Secrets come from AWS Secrets Manager only; see README.md for what to fill in first.
set -euo pipefail

: "${AWS_REGION:?}" "${ROOT_DOMAIN:?}" "${ACME_EMAIL:?}" "${ACME_SERVER:?}"
export AWS_REGION # read by flux envsubst

stage=core
stack=$stage
domain=$stage.$ROOT_DOMAIN
dir=$(cd "$(dirname "$0")" && pwd)

# Fail before creating anything if a secret has no value. Only the version id is output.
for secret in logistics/flux/ssh-private-key logistics/flux/ssh-known-hosts; do
  aws secretsmanager get-secret-value --secret-id "$secret" --query VersionId --output text >/dev/null
done
# The token must also be in the right format.
bash "$dir/cloudflare-ns.sh" --check

aws cloudformation deploy \
  --stack-name "$stack" \
  --template-file "$dir/core.yaml" \
  --parameter-overrides "Stage=$stage" "Domain=$domain" \
  --capabilities CAPABILITY_IAM \
  --no-fail-on-empty-changeset

output() {
  aws cloudformation describe-stacks --stack-name "$stack" \
    --query "Stacks[0].Outputs[?OutputKey=='$1'].OutputValue" --output text
}

cluster=$(output ClusterName)
aws eks update-kubeconfig --name "$cluster"

# shellcheck disable=SC2046 # one argument per nameserver
bash "$dir/cloudflare-ns.sh" "$domain" $(output NameServers)

flux install --components-extra=image-reflector-controller,image-automation-controller

# Values Flux substitutes into ${VAR} placeholders.
account=$(aws sts get-caller-identity --query Account --output text)
issuer=$(output OidcIssuerUrl)
zone=$(output HostedZoneId)
IDP_SECRETS_ROLE_ARN=$(output IdpSecretsRoleArn)
export IDP_SECRETS_ROLE_ARN # read by flux envsubst

kubectl create configmap platform-vars -n flux-system \
  --from-literal=ENV_PREFIX="$stage" \
  --from-literal=DOMAIN="$domain" \
  --from-literal=IDP_SECRETS_ROLE_ARN="$IDP_SECRETS_ROLE_ARN" \
  --from-literal=AWS_ACCOUNT_ID="$account" \
  --from-literal=AWS_REGION="$AWS_REGION" \
  --from-literal=CLUSTER_NAME="$cluster" \
  --from-literal=CLUSTER_SECURITY_GROUP_ID="$(output ClusterSecurityGroupId)" \
  --from-literal=EKS_NODE_ROLE_NAME="$(output NodeRoleName)" \
  --from-literal=VPC_ID="$(output VpcId)" \
  --from-literal=OIDC_PROVIDER_ARN="$(output OidcProviderArn)" \
  --from-literal=OIDC_PROVIDER_URL="${issuer#https://}" \
  --from-literal=HOSTED_ZONE_ID="$zone" \
  --from-literal=HOSTED_ZONE_ARN="arn:aws:route53:::hostedzone/$zone" \
  --from-literal=CERT_ISSUER_NAME="$stage-acme-cert-issuer" \
  --from-literal=ACME_EMAIL="$ACME_EMAIL" \
  --from-literal=ACME_SERVER="$ACME_SERVER" \
  --dry-run=client -o yaml | kubectl apply -f -

# Flux needs the Git deploy key to pull this repo, and this repo installs External
# Secrets, which delivers the key. So apply those two folders from this checkout,
# rendered the way Flux renders them. Flux adopts the objects later.
render() {
  kubectl kustomize "$dir/../base/platform/$1" | flux envsubst --strict
}

manifests=$(render external-secrets)
printf '%s\n' "$manifests" | kubectl apply -f -
kubectl wait helmrelease.helm.toolkit.fluxcd.io/external-secrets \
  -n external-secrets --for=condition=Ready --timeout=10m

manifests=$(render external-secrets-store)
# The webhook can refuse requests for a short while after the release is ready.
for attempt in {1..30}; do
  printf '%s\n' "$manifests" | kubectl apply -f - && break
  ((attempt < 30)) || exit 1
  sleep 10
done
kubectl wait externalsecret.external-secrets.io/flux-git-auth \
  -n flux-system --for=condition=Ready --timeout=5m

kubectl apply -k "$dir/../platforms/$stage/flux"

kubectl wait kustomization.kustomize.toolkit.fluxcd.io/platform-post \
  -n flux-system --for=condition=Ready --timeout=30m
