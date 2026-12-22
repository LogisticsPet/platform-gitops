# Core platform bootstrap

`core.yaml` creates only what Flux and Crossplane cannot create for themselves.
Run it from GitHub Actions: **Core create** and **Core destroy**.

## Before the first run

1. Destroy the old CDKTF-managed `core` with the old workflow. Merge this change to `main` only after that,
   because a running cluster reconciles `main` (see [crossplane-migration.md](crossplane-migration.md)).
2. Deploy the updated `github-oidc` stack from `aws-account-bootstrap` (adds `iam/seed-policy.json`).
3. Add these repository secrets: `AWS_ROLE_ARN`, `AWS_REGION`, `ROOT_DOMAIN`, `CLOUDFLARE_API_TOKEN`,
   `ACME_EMAIL`, `ACME_SERVER`.

The Git deploy key is read from AWS Secrets Manager (`logistics/flux/ssh-private-key` and
`logistics/flux/ssh-known-hosts`).

While you rebuild often, point `ACME_SERVER` at the Let's Encrypt staging directory. The production
server allows 5 identical certificates a week.

## Cluster access

Only the role that created the stack is cluster admin.

## If destroy fails

Destroy refuses while any `Platform` exists, because it would delete that platform's cloud
resources. Delete the platforms first; the script prints the commands.

The script stops before deleting the stack when something is left behind. Fix the cause and run it again.
