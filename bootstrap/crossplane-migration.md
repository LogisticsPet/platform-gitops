# Crossplane 1.18 (`upbound`) to 2.5 (`crossplane-contrib`)

A new `core` needs no migration. **Do not merge this change while an older `core` is running.**

- A CDKTF-built `core` still reconciles `main` with `prune: true`. `provider-aws-iam` is renamed, so
  Flux would delete that Provider and with it the IAM CRDs and their objects.
- Crossplane cannot skip minor versions, and v2 can only be reached from v1.20.

Destroy the old `core` first (step 1 of [README.md](README.md)).

## What keeps resources safe

- The tool IAM, S3 and RDS manifests are unchanged. The `crossplane-contrib` providers still serve the
  cluster-scoped `*.aws.upbound.io` kinds. Do not move them to the namespaced `*.m.upbound.io` kinds
  by editing the files: Flux would delete the old objects, and Crossplane the AWS resources.
- `platform-providers` has `prune: false`.
- `provider-aws-s3` and `provider-aws-rds` keep their object names.

## Keeping a running 1.18 core

Only for a `core` that was built by this bootstrap and holds resources worth keeping. **This has never
been run.** Try it on a throwaway cluster first.

1. Suspend Flux.

   ```bash
   flux suspend kustomization --all
   flux suspend helmrelease crossplane -n crossplane-system
   ```

2. Back up, and stop any deletion from reaching AWS.

   ```bash
   kubectl get managed -o yaml > managed-backup.yaml
   kubectl get managed -o name | xargs -I{} kubectl patch {} --type=merge -p '{"spec":{"deletionPolicy":"Orphan"}}'
   ```

3. Stop Flux from pruning when it resumes. Use this branch's `sync.yaml`, and mark the Provider that
   is renamed.

   ```bash
   kubectl apply -k platforms/core/flux
   kubectl annotate providers.pkg.crossplane.io provider-aws-iam kustomize.toolkit.fluxcd.io/prune=disabled
   ```

4. Upgrade Crossplane one minor at a time: 1.19, 1.20, then 2.0 to 2.5. Before leaving 1.20, run
   `crossplane beta upgrade check` with the 1.20 CLI. After each step, wait for every Provider to be
   Healthy.

   ```bash
   helm upgrade crossplane crossplane --repo https://charts.crossplane.io/stable \
     -n crossplane-system --reuse-values --version <version>
   ```

5. Deactivate the old provider revisions, so they give up control of their CRDs. There are four
   Providers: `provider-aws-iam`, `-s3`, `-rds` and the family provider that was installed as a
   dependency (check its name with `kubectl get providers.pkg.crossplane.io`). For each:

   ```bash
   kubectl patch providers.pkg.crossplane.io <provider> --type=merge -p '{"spec":{"revisionActivationPolicy":"Manual"}}'
   kubectl patch providerrevisions.pkg.crossplane.io <its active revision> --type=merge -p '{"spec":{"desiredState":"Inactive"}}'
   ```

6. Install the new providers, then let `-s3` and `-rds` activate their new revisions.

   ```bash
   kubectl kustomize --load-restrictor=LoadRestrictionsNone platforms/core/platform-providers | kubectl apply -f -
   kubectl patch providers.pkg.crossplane.io provider-aws-s3 --type=merge -p '{"spec":{"revisionActivationPolicy":"Automatic"}}'
   kubectl patch providers.pkg.crossplane.io provider-aws-rds --type=merge -p '{"spec":{"revisionActivationPolicy":"Automatic"}}'
   ```

7. Wait until all are Healthy. Check that each CRD is now controlled by a **new** revision (the owner
   with `controller: true`):

   ```bash
   kubectl get crd roles.iam.aws.upbound.io providerconfigs.aws.upbound.io -o jsonpath='{range .items[*]}{.metadata.name}{" "}{.metadata.ownerReferences}{"\n"}{end}'
   ```

   Only then delete the two old Providers that were replaced under a new name:

   ```bash
   kubectl delete providers.pkg.crossplane.io provider-aws-iam <old family provider>
   ```

8. Set `deletionPolicy` back to `Delete` (same command as step 2), merge, and resume:

   ```bash
   flux resume helmrelease crossplane -n crossplane-system
   flux resume kustomization --all
   ```
