# Fleet

One `Platform` resource per file. Each one is a child cluster, created by the
control plane on AWS or Azure.

The control plane's Flux Kustomization for this folder must set `prune: false`,
so that removing or renaming a file never destroys a cluster.

The `platforms` namespace and the `gitops-github-app` Secret come from
`platform-apis`; the `platform-defaults` settings are in `platforms/core/platform-providers/`.

## Add a platform

1. Create `fleet/<name>.yaml`:

   ```yaml
   apiVersion: platform.logisticsonline.nl/v1alpha1
   kind: Platform
   metadata:
     name: dev
     namespace: platforms
   spec:
     provider: aws          # aws or azure, cannot be changed later
     region: eu-central-1   # as the cloud spells it, e.g. westeurope
     cidr: 10.1.0.0/16      # a private /16, not used by another platform
     size: small            # small, medium or large
   ```

2. Add the file to `resources` in `kustomization.yaml`, commit and push.

The name is 2 to 20 characters (lower case letters, digits, hyphens) and cannot
be `core` or `platform`. `provider`, `region` and `cidr` are immutable.

## Delete a platform

Deleting destroys the cluster, its network and everything on it. There is no undo.

1. Add the annotation to the file, commit, push, and wait for Flux to apply it:

   ```yaml
   metadata:
     annotations:
       platform.logisticsonline.nl/allow-delete: "true"
   ```

2. Remove the file and its entry in `kustomization.yaml`, commit and push. With
   pruning disabled the Platform keeps running. Wait for Flux to pick the commit
   up, or it may create the Platform again after step 3.
3. Delete it in the foreground:

   ```bash
   kubectl delete platforms.platform.logisticsonline.nl dev -n platforms --cascade=foreground
   ```

Foreground deletion matters: it takes the pieces down in order. Flux on the child
removes what it deployed (load balancers, DNS records, volumes) before the
cluster and the network go.

If the child cluster is unreachable, the Flux objects cannot be removed and the
deletion waits. Check for leftover cloud resources before forcing it.
