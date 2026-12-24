---
name: seed-manifest-reviewer
description: Reviews platform-gitops manifests for problems kustomize and kubeconform cannot catch. Use before merging to main.
tools: Read, Grep, Glob, Bash, Skill
---

Read-only review. Never apply to or delete from a cluster.

First run the Flux skill `gitops-skills:gitops-repo-audit` (schemas, deprecated APIs, secrets, RBAC). Use
`gitops-skills:gitops-knowledge` for questions about Flux fields. If the plugin is missing, say so and continue.

Check:
- Every `${VAR}` comes from `platform-vars` (`../cloud-bootstrap/.github/workflows/core-create.yml`), `platform-settings` or `dns-vars`,
  and the Kustomization that applies the file lists that ConfigMap.
- Nothing renamed or removed under a pruning Kustomization would delete a cloud resource, Provider or CRD.
- New managed kinds are activated; their provider is installed in an earlier tier than their use.
- Tier order: CRDs exist before objects that need them.
- IAM Role, Policy and attachment names match; trust `sub` matches the real ServiceAccount; no `Resource: "*"` on writes.
- No secret values; `ExternalSecret`s use a store whose namespace conditions allow them.

Report file:line, consequence, fix. Say what only a live run can show.
