#!/usr/bin/env bash
# Destroys the core platform. Everything created outside the CloudFormation stack
# (load balancers, volumes, Crossplane resources, DNS records) is removed first.
# Stops rather than deleting the stack if something is left. Safe to run again.
set -euo pipefail

: "${AWS_REGION:?}" "${ROOT_DOMAIN:?}"

stage=core
stack=$stage
cluster=$stage-eks
domain=$stage.$ROOT_DOMAIN
dir=$(cd "$(dirname "$0")" && pwd)

# Retries until the command succeeds and prints nothing (or 0).
wait_until_empty() {
  local out
  for _ in {1..60}; do
    out=$("$@") && [[ -z $out || $out == 0 ]] && return 0
    sleep 10
  done
  echo "Timed out waiting for: $*" >&2
  return 1
}

has_crd() {
  [[ -n $(kubectl get crd "$1" --ignore-not-found -o name) ]]
}

# Platforms are whole child platforms. Deleting managed resources below would
# destroy their networks and clusters, so they have to be deleted first.
refuse_if_platforms_exist() {
  local crd platforms
  # Not has_crd: a failing kubectl must stop the script, not skip the check.
  crd=$(kubectl get crd platforms.platform.logisticsonline.nl --ignore-not-found -o name)
  [[ -n $crd ]] || return 0
  platforms=$(kubectl get platforms.platform.logisticsonline.nl --all-namespaces \
    -o jsonpath='{range .items[*]}  {.metadata.namespace}/{.metadata.name}{"\n"}{end}')
  [[ -z $platforms ]] && return 0

  cat >&2 <<EOF
Refusing to destroy $cluster: it is the control plane of these platforms:
$platforms
Destroying it would delete their cloud resources. Nothing has been changed.
For each platform, remove its file from fleet/, merge, then run:
  kubectl annotate platform <name> -n <namespace> platform.logisticsonline.nl/allow-delete=true
  kubectl delete platform <name> -n <namespace> --cascade=foreground
Run this script again when "kubectl get platforms -A" shows none.
EOF
  return 1
}

cleanup_cluster() {
  aws eks update-kubeconfig --name "$cluster"
  kubectl get namespaces >/dev/null # fail here if the API server is unreachable
  refuse_if_platforms_exist

  echo "--- suspending Flux so nothing is re-created"
  if has_crd kustomizations.kustomize.toolkit.fluxcd.io; then
    kubectl get kustomizations.kustomize.toolkit.fluxcd.io -n flux-system -o name |
      xargs -r -I{} kubectl patch {} -n flux-system --type=merge -p '{"spec":{"suspend":true}}'
  fi

  # External Secrets stays too: managed resources may need the Secrets it owns to be
  # deleted, and uninstalling it removes its CRDs and with them those Secrets.
  echo "--- uninstalling Helm releases (Crossplane stays until its resources are gone)"
  if has_crd helmreleases.helm.toolkit.fluxcd.io; then
    kubectl get helmreleases.helm.toolkit.fluxcd.io -A -o json |
      jq -r '.items[] | select(.metadata.name != "crossplane" and .metadata.name != "external-secrets") | "\(.metadata.namespace) \(.metadata.name)"' |
      while read -r namespace name; do
        kubectl delete helmreleases.helm.toolkit.fluxcd.io "$name" -n "$namespace" --timeout=10m
      done
  fi

  echo "--- removing remaining workloads, load balancers and volumes"
  local namespace
  for namespace in $(kubectl get namespaces -o json |
    jq -r '.items[].metadata.name | select(test("^(kube-.*|flux-system|crossplane-system|external-secrets)$") | not)'); do
    kubectl delete deployments,statefulsets,ingresses,persistentvolumeclaims --all -n "$namespace" --timeout=10m
  done
  kubectl get services -A -o json |
    jq -r '.items[] | select(.spec.type == "LoadBalancer") | "\(.metadata.namespace) \(.metadata.name)"' |
    while read -r namespace name; do
      kubectl delete service "$name" -n "$namespace" --timeout=10m
    done
  wait_until_empty kubectl get persistentvolumes -o name

  local vpc
  vpc=$(aws eks describe-cluster --name "$cluster" --query cluster.resourcesVpcConfig.vpcId --output text)
  wait_until_empty aws elbv2 describe-load-balancers \
    --query "length(LoadBalancers[?VpcId=='$vpc'])" --output text

  echo "--- deleting Crossplane managed resources"
  if [[ -n $(kubectl api-resources --categories=managed -o name) ]]; then
    kubectl delete managed --all --all-namespaces --timeout=15m
    wait_until_empty kubectl get managed --all-namespaces -o name
  fi

  echo "--- removing nodes"
  kubectl delete nodepools.karpenter.sh --all --timeout=10m ||
    echo "Node pools not fully removed, continuing"
}

# cert-manager and external-dns write records that would block deleting the zone.
empty_hosted_zone() {
  local zone changes
  zone=$(aws cloudformation describe-stack-resources --stack-name "$stack" \
    --query "StackResources[?LogicalResourceId=='HostedZone'].PhysicalResourceId" --output text)
  [[ -n $zone ]] || return 0
  aws route53 get-hosted-zone --id "$zone" >/dev/null 2>&1 || return 0

  changes=$(aws route53 list-resource-record-sets --hosted-zone-id "$zone" --output json |
    jq -c --arg apex "$domain." '[.ResourceRecordSets[]
      | select((.Name == $apex and (.Type == "NS" or .Type == "SOA")) | not)
      | {Action: "DELETE", ResourceRecordSet: .}]')
  [[ $changes == "[]" ]] && return 0

  aws route53 change-resource-record-sets --hosted-zone-id "$zone" \
    --change-batch "{\"Changes\": $changes}" >/dev/null
}

if ! err=$(aws cloudformation describe-stacks --stack-name "$stack" 2>&1 >/dev/null); then
  if [[ $err == *"does not exist"* ]]; then
    echo "Stack $stack does not exist, nothing to destroy"
    exit 0
  fi
  echo "$err" >&2
  exit 1
fi

# The DNS delegation is removed near the end. Check that the token is there before
# changing anything. Only the version id is output.
aws secretsmanager get-secret-value --secret-id logistics/cloudflare/api-token \
  --query VersionId --output text >/dev/null

if err=$(aws eks describe-cluster --name "$cluster" 2>&1 >/dev/null); then
  cleanup_cluster
elif [[ $err != *ResourceNotFoundException* ]]; then
  echo "$err" >&2
  exit 1
fi

echo "--- removing DNS records and delegation"
empty_hosted_zone
bash "$dir/cloudflare-ns.sh" "$domain"

echo "--- deleting stack $stack"
aws cloudformation delete-stack --stack-name "$stack"
aws cloudformation wait stack-delete-complete --stack-name "$stack"
