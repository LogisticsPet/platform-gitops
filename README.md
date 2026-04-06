# gitops-seed

GitOps repository for the LogisticsPet platform infrastructure.
Reconciled by [Flux CD](https://fluxcd.io/) v2 from EKS clusters provisioned via CDKTF.

---

## Structure

```
base/platform/          # Shared platform tools — all clusters reference this
  crossplane/           # Crossplane + provider-aws-iam (IAM role factory)
  cert-manager/         # TLS certificates via Let's Encrypt ACME DNS-01
  cert-manager-issuer/  # ClusterIssuer (ACME)
  external-dns/         # Route53 record sync
  cluster-autoscaler/   # EC2 node scaling
  aws-lb-controller/    # NLB provisioning
  istio/                # Service mesh (base + istiod + ingressgateway)
  network-policies/     # Per-namespace NetworkPolicy (deny-all ingress baseline)
  kustomization.yaml    # Root — lists all tools above

platforms/
  core/                 # core EKS cluster
    platform/           # → ../../../base/platform
    apps/               # Workloads (namespaces = logical environments)
  dev/
  test/
```

## How Flux uses this repo

CDKTF creates two Flux `Kustomization` resources per cluster:

| Kustomization | Path | Purpose |
|---|---|---|
| `platform` | `platforms/{stage}/platform/` | Platform tools (cert-manager, Crossplane, etc.) |
| `apps` | `platforms/{stage}/apps/` | Application workloads |

Both use `postBuild.substituteFrom` referencing the `platform-vars` ConfigMap (injected by CDKTF at deploy time) to resolve `${VAR}` placeholders at reconcile time.

## Platform variables

All `${VAR}` placeholders in manifests are resolved by Flux from the `platform-vars` ConfigMap in `flux-system`.
Values are set by CDKTF at cluster deploy time.

| Variable | Example | Description |
|---|---|---|
| `ENV_PREFIX` | `core` | Stage prefix — used in all IRSA role names |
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
