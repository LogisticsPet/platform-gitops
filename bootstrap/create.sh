#!/usr/bin/env bash
# Creates the core platform: CloudFormation seed, DNS delegation, Flux.
# Flux and Crossplane do the rest. Safe to run again.
set -euo pipefail

: "${AWS_REGION:?}" "${ROOT_DOMAIN:?}" "${CLOUDFLARE_API_TOKEN:?}" "${ACME_EMAIL:?}" "${ACME_SERVER:?}"

stage=core
stack=$stage
domain=$stage.$ROOT_DOMAIN
dir=$(cd "$(dirname "$0")" && pwd)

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

# Git deploy key, kept in AWS Secrets Manager.
tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT
aws secretsmanager get-secret-value --secret-id logistics/flux/ssh-private-key \
  --query SecretString --output text >"$tmp/identity"
aws secretsmanager get-secret-value --secret-id logistics/flux/ssh-known-hosts \
  --query SecretString --output text >"$tmp/known_hosts"
kubectl create secret generic flux-git-auth -n flux-system \
  --from-file="$tmp/identity" --from-file="$tmp/known_hosts" \
  --dry-run=client -o yaml | kubectl apply -f -

# Values Flux substitutes into ${VAR} placeholders.
account=$(aws sts get-caller-identity --query Account --output text)
issuer=$(output OidcIssuerUrl)
zone=$(output HostedZoneId)

kubectl create configmap platform-vars -n flux-system \
  --from-literal=ENV_PREFIX="$stage" \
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

kubectl apply -k "$dir/../platforms/$stage/flux"

kubectl wait kustomization.kustomize.toolkit.fluxcd.io/platform-post \
  -n flux-system --for=condition=Ready --timeout=30m
