# gitops-seed

GitOps repository for the LogisticsPet platform infrastructure.
Reconciled by [Flux CD](https://fluxcd.io/) v2 from EKS clusters provisioned via CDKTF.

---

## Structure

```
base/platform/          # Shared platform tools — all clusters reference this
  crossplane/           # Crossplane 2.5 + crossplane-contrib AWS providers (IAM role factory)
  external-secrets/     # External Secrets Operator — tier 1
  external-secrets-store/ # ClusterSecretStore (AWS Secrets Manager) + Git deploy key — tier 2
  cert-manager/         # TLS certificates via Let's Encrypt ACME DNS-01
  cert-manager-issuer/  # ClusterIssuer (ACME) — tier 4, post-platform
  external-dns/         # Route53 record sync
  istio/                # Service mesh (base + istiod + ingressgateway)
  monitoring/           # kube-prometheus-stack + Loki (S3 backend)
  node-config/          # EKS Auto Mode NodeClass + NodePool
  network-policies/     # Per-namespace NetworkPolicy (deny-all ingress baseline)
  kustomization.yaml    # Root — lists all tools above

platforms/
  core/                 # core EKS cluster (5-tier Kustomization structure)
    platform-bootstrap/ # → base/platform-bootstrap (Crossplane and External Secrets HelmReleases, tier 1)
    platform-providers/ # → base/platform-providers (Crossplane providers and the secret store, tier 2)
    platform/           # → base/platform (all tools, tier 3)
    platform-post/      # → base/platform-post (ClusterIssuer, tier 4)
    apps/               # Workloads (namespaces = logical environments, tier 5)
  dev/
  test/
```

## How Flux uses this repo

CDKTF creates a `GitRepository` source and **five** `Kustomization` resources per cluster (the 5-tier bootstrap sequence):

| Tier | Kustomization | Path | Wait | Purpose |
|---|---|---|---|---|
| 1 | `platform-bootstrap` | `platforms/{stage}/platform-bootstrap/` | `true` | Crossplane and External Secrets HelmReleases — applies on a blank cluster |
| 2 | `platform-providers` | `platforms/{stage}/platform-providers/` | `true` | AWS providers, DeploymentRuntimeConfig, activation policy, secret store |
| 3 | `platform` | `platforms/{stage}/platform/` | `true` | All platform tools (cert-manager, Istio, monitoring, …) |
| 4 | `platform-post` | `platforms/{stage}/platform-post/` | `true` | CRD-dependent resources (cert-manager ClusterIssuer) |
| 5 | `apps` | `platforms/{stage}/apps/` | `false` | Application workloads |

All tiers use `postBuild.substituteFrom` referencing the `platform-vars` ConfigMap (injected by CDKTF at deploy time) to resolve `${VAR}` placeholders at reconcile time. A failure in any tier cascades downstream as `DependencyNotReady`.

## Platform variables

All `${VAR}` placeholders in manifests are resolved by Flux from the `platform-vars` ConfigMap in `flux-system`.
Values are set by CDKTF at cluster deploy time.

| Variable | Example | Description |
|---|---|---|
| `ENV_PREFIX` | `core` | Stage prefix — used in all IRSA role names |
| `DOMAIN` | `core.example.com` | The platform's DNS zone (`<stage>.ROOT_DOMAIN`), set by `bootstrap/create.sh` |
| `IDP_SECRETS_ROLE_ARN` | `arn:aws:iam::123456789012:role/core-IdpSecretsRole-...` | Role behind the `aws-secrets-manager-idp` store |
| `AWS_ACCOUNT_ID` | `044964284165` | AWS account |
| `AWS_REGION` | `eu-central-1` | Cluster region |
| `CLUSTER_NAME` | `core-eks` | EKS cluster name |
| `OIDC_PROVIDER_ARN` | `arn:aws:iam::...` | EKS OIDC provider ARN |
| `OIDC_PROVIDER_URL` | `oidc.eks...` | EKS OIDC provider URL (no `https://`) |
| `CROSSPLANE_ROLE_ARN` | `arn:aws:iam::...` | Crossplane bootstrap IRSA role |
| `FLUX_IMAGE_ROLE_ARN` | `arn:aws:iam::...` | Flux image-reflector IRSA role |
| `VPC_ID` | `vpc-...` | VPC ID |
| `HOSTED_ZONE_ID` | `Z...` | Route53 hosted zone ID |
| `HOSTED_ZONE_ARN` | `arn:aws:route53:::...` | Route53 hosted zone ARN |
| `CERT_ISSUER_NAME` | `core-acme-cert-issuer` | ClusterIssuer name |
| `ACME_EMAIL` | `...` | Let's Encrypt registration email |
| `ACME_SERVER` | `https://acme-v02...` | Let's Encrypt ACME directory URL |

## Secrets

AWS Secrets Manager is the only source of secrets. External Secrets Operator brings them into the
cluster through the `ClusterSecretStore` `aws-secrets-manager`; never commit a `Secret` or create
one by hand. The secrets have to be filled in before the platform is created: see
[bootstrap/README.md](bootstrap/README.md#secrets).

## IRSA naming convention

All tool IAM roles follow the pattern `${ENV_PREFIX}-{tool}-irsa` and are created by Crossplane via `Role`/`Policy`/`RolePolicyAttachment` CRDs in `base/platform/{tool}/iam.yaml`.
ARNs are constructed in HelmRelease values as `arn:aws:iam::${AWS_ACCOUNT_ID}:role/${ENV_PREFIX}-{tool}-irsa`.
No hardcoded ARNs anywhere in this repo.

## Adding a new platform tool

1. Create `base/platform/{tool}/` with:
   - `kustomization.yaml`
   - `sources.yaml` (HelmRepository)
   - `{tool}.yaml` (HelmRelease)
   - `iam.yaml` (Crossplane `Role` + `Policy` + `RolePolicyAttachment`)
2. Add `- {tool}` to `base/platform/kustomization.yaml`

No CDKTF changes required unless the tool needs a bootstrap IRSA role (only Flux image-reflector and Crossplane qualify).

## Adding a new platform (EKS cluster)

1. Create `platforms/{name}/platform/kustomization.yaml` pointing to `../../../base/platform`
2. Create `platforms/{name}/apps/kustomization.yaml`
3. Instantiate `CorePlatform` in the CDKTF stack with `stage: '{name}'`
