---
name: validate-seed
description: Builds every Flux tier of platform-gitops offline. Use after editing any manifest.
---

From the repository root:

```bash
for d in base/platform base/platform/external-secrets base/platform/external-secrets-store base/platform/ecr \
  platforms/core/{flux,platform-bootstrap,platform-providers,platform,ecr,dns,platform-post,apps} \
  platforms/{dev,test}/{platform-bootstrap,platform-providers,platform,apps} fleet children/base; do
  kubectl kustomize --load-restrictor=LoadRestrictionsNone "$d" >/dev/null && echo "ok $d" || echo "FAIL $d"
done
```

The load restrictor flag matches Flux, which allows references outside the folder.
