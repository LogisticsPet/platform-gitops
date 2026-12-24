# platform-gitops

What [Flux](https://fluxcd.io/) keeps applying on `core`, the control plane cluster. Crossplane
creates the cloud resources. `core` itself is created and destroyed from
[core-bootstrap](https://github.com/LogisticsPet/core-bootstrap).

A push to `main` changes the running cluster.

## Structure

```
base/platform/            # Shared platform tools
  crossplane/             # Crossplane, ProviderConfig, IAM/S3/RDS providers
  external-secrets/       # External Secrets Operator
  external-secrets-store/ # ClusterSecretStores and the Git credentials
  cert-manager/           # TLS certificates (Let's Encrypt, DNS-01)
  cert-manager-issuer/    # ClusterIssuer
  external-dns/           # Route53 record sync
  ecr/                    # core's image repository
  istio/                  # base, istiod, ingress gateway
  monitoring/             # kube-prometheus-stack, Loki (S3)
  node-config/            # StorageClass (EKS Auto Mode; nodes come from its built-in pool)
  network-policies/
platforms/core/           # One folder per Flux Kustomization, see below
platforms/{dev,test}/     # Not wired to any cluster
fleet/                    # One Platform resource per child cluster
children/base/            # What child clusters reconcile
```

## How Flux uses this repository

core-bootstrap creates the `GitRepository` and `Kustomization` `flux-system`, pointed at
`platforms/core/flux/`, which declares both again and everything below.

| Kustomization | Path | After | Holds |
|---|---|---|---|
| `platform-bootstrap` | `platforms/core/platform-bootstrap/` | | Crossplane and External Secrets |
| `platform-providers` | `platforms/core/platform-providers/` | `platform-bootstrap` | Providers (healthy), secret stores, `platform-defaults` |
| `platform` | `platforms/core/platform/` | `platform-providers` | Platform tools and their IAM roles |
| `core-ecr` | `platforms/core/ecr/` | `platform`, `platform-apis-providers` | ECR repository |
| `core-dns` | `platforms/core/dns/` | `platform-apis` | `DNSZone` `core-zone` (`platform.logisticsonline.nl`), `dns-vars` |
| `platform-post` | `platforms/core/platform-post/` | `platform`, `core-dns` | Route53 policies, `ClusterIssuer` |
| `apps` | `platforms/core/apps/` | `platform-post` | Workloads |

[platform-apis](https://github.com/LogisticsPet/platform-apis) is a second repository.
`platform-apis-flux` (after `platform-providers`) applies its `install/flux/` folder, which adds
`platform-apis-providers`, `platform-apis-config`, `platform-apis` and `fleet`.

## Variables

Flux replaces `${VAR}` placeholders from these ConfigMaps in `flux-system`.

| ConfigMap | Written by | Variables |
|---|---|---|
| `platform-vars` | core-bootstrap **Core create** workflow | `ENV_PREFIX`, `DOMAIN`, `AWS_ACCOUNT_ID`, `AWS_REGION`, `CLUSTER_NAME`, `CLUSTER_SECURITY_GROUP_ID`, `EKS_NODE_ROLE_NAME`, `VPC_ID`, `OIDC_PROVIDER_ARN`, `OIDC_PROVIDER_URL`, `IDP_SECRETS_ROLE_ARN`, `CERT_ISSUER_NAME`, `ACME_SERVER` |
| `platform-settings` | Git (`platforms/core/flux/`) | `CLOUDFLARE_ZONE_ID`, `ACME_EMAIL` |
| `dns-vars` | Crossplane, from the zone's status | `HOSTED_ZONE_ID` |

kustomize drops quotes around a placeholder. Where a value could be all digits, write
`${quote}${VAR}${quote}` and set `quote: '"'` in the Kustomization's `postBuild.substitute`.

## Before the first create

- In `platforms/core/flux/platform-settings.yaml`, set the Cloudflare zone ID and the ACME email. The zone ID cannot be changed on an
  existing `DNSZone`: with a wrong value, delete `core-zone` and let Flux create it again.

## Secrets

AWS Secrets Manager is the only source. External Secrets Operator reads it; never commit a `Secret`.
Flux authenticates to GitHub as a GitHub App: `flux-git-auth` comes from
`logistics/flux/github-app-client-id` and `github-app-private-key`. The entries are described in
core-bootstrap.

## IAM

Tool roles are named `${ENV_PREFIX}-{tool}-irsa` and created by Crossplane from
`base/platform/{tool}/iam.yaml`. Policies that need the zone ID are in `dns-policy.yaml` and applied
by `platform-post`.

## Adding a platform tool

1. Create `base/platform/{tool}/` with `kustomization.yaml`, `sources.yaml`, `{tool}.yaml` and, if it
   calls AWS, `iam.yaml`.
2. Add it to `base/platform/kustomization.yaml` and add a NetworkPolicy under `network-policies/`.
3. A new managed resource kind needs an entry in `base/platform/crossplane/activation-policy.yaml`.
