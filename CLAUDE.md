# platform-gitops

What Flux reconciles on `core`. Crossplane 2.5 creates cloud resources.
For this repository these notes override the parent `LogisticsPet/CLAUDE.md`.

Plan: `../../documentation/docs/infrastructure/adr-implementation-plan.md`. Branch: `feature/adr-implementation`.
`core` is created and destroyed from `../core-bootstrap` (ADR-0002).

## Layout
- `base/platform/{tool}/` shared tools
- `platforms/core/` one folder per Flux Kustomization, all wired in `platforms/core/flux/sync.yaml` (table in README.md)
- `platforms/core/flux/` is the root: no `postBuild`, so no `${VAR}` there
- `fleet/` one `Platform` per child cluster; `children/base/` what children reconcile (cloud neutral, no Crossplane)

## Rules
- A push to `main` changes the running cluster.
- `flux`, `platform-providers`, `core-ecr`, `core-dns`, `fleet` and Providers are never pruned.
- Tool IAM stays on cluster-scoped `*.aws.upbound.io` kinds. Moving a file to `*.m.upbound.io` deletes the cloud resource.
- A new managed kind needs an entry in `crossplane/activation-policy.yaml` (ECR kinds are activated in `platform-apis`).
- IAM and family providers are only seeded here (`ssa: IfNotPresent`); upgrade them in `platform-apis`. S3 and RDS
  providers belong here.
- Secrets: AWS Secrets Manager through `ExternalSecret` only (ADR-0003).
- `${VAR}` values come from `platform-vars` (core-bootstrap **Core create** workflow), `platform-settings` (Git) and `dns-vars`
  (written in the cluster); add a variable at its source before using it.
- Tool roles are `${ENV_PREFIX}-{tool}-irsa`; scope IAM resources to ARNs.

## Check
`/validate-seed`; review with the `seed-manifest-reviewer` agent.
