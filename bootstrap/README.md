# Core platform bootstrap

`core.yaml` creates only what Flux and Crossplane cannot create for themselves.
Run it from GitHub Actions: **Core create** and **Core destroy**.

## Before the first run

1. Destroy the old CDKTF-managed `core` with the old workflow. Merge this change to `main` only after that,
   because a running cluster reconciles `main` (see [crossplane-migration.md](crossplane-migration.md)).
2. Deploy the updated `github-oidc` stack from `aws-account-bootstrap` (adds `iam/seed-policy.json`
   and read access to `logistics/cloudflare/*`).
3. Deploy the `secrets` stack from `aws-account-bootstrap`, in the same region as the platform,
   then [fill in the secrets](#secrets).
4. Add these repository secrets: `AWS_ROLE_ARN`, `AWS_REGION`, `ROOT_DOMAIN`, `ACME_EMAIL`,
   `ACME_SERVER`. Delete `CLOUDFLARE_API_TOKEN` if it is still there.

While you rebuild often, point `ACME_SERVER` at the Let's Encrypt staging directory. The production
server allows 5 identical certificates a week.

## Secrets

AWS Secrets Manager is the only source of secrets. Nothing is typed into `kubectl` or `helm`,
written to a file or committed. Fill the values in the AWS console.

These must have a value before **Core create** (it checks and stops if one does not):

| Secret | Value |
|---|---|
| `logistics/flux/ssh-private-key` | Git deploy key of this repository |
| `logistics/flux/ssh-known-hosts` | `known_hosts` lines for `github.com` |
| `logistics/cloudflare/api-token` | Cloudflare API token that can edit DNS in the `ROOT_DOMAIN` zone, as plaintext |

The other `logistics/*` secrets are listed in the `aws-account-bootstrap` README. Fill them in
before deploying whatever reads them.

In the cluster, External Secrets Operator reads them with EKS Pod Identity through the
`ClusterSecretStore` `aws-secrets-manager`, which only the `flux-system` and `platforms`
namespaces may use. It can read `logistics/{flux,abstractions,children,cloudflare}/*`. The `idp`
namespace has its own store, `aws-secrets-manager-idp`, limited to `logistics/idp/*`. Namespaced
`SecretStore`s are switched off on core.

Flux needs the deploy key to pull the repository that installs External Secrets. So the first
time, `create.sh` applies `base/platform/external-secrets` and
`base/platform/external-secrets-store` from the local checkout, and Flux adopts those objects.

## Cluster access

Only the role that created the stack is cluster admin.

## If destroy fails

Destroy refuses while any `Platform` exists, because it would delete that platform's cloud
resources. Delete the platforms first; the script prints the commands.

The script stops before deleting the stack when something is left behind. Fix the cause and run it again.
