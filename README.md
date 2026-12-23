# Spendle deployment template

Deploy [Spendle](https://spendle.mtdtechnology.net) on your own Kubernetes cluster with
[Argo CD](https://argo-cd.readthedocs.io). Make a copy of this repository, fill in one file,
and Argo CD installs and keeps everything up to date from Git.

Works on Amazon EKS, Azure AKS and on-premise Kubernetes (RKE2, kubeadm, k3s, OpenShift).
The full reference architecture is in the [Spendle documentation](https://spendle.mtdtechnology.net/docs/architecture).

```
bootstrap/root-app.yaml ──► charts/spendle-platform + spendle.yaml   the app-of-apps and your configuration
                               │
  wave -20  AppProject "spendle"
  wave  -3  ingress-nginx, cert-manager, External Secrets  (upstream charts, each optional)
  wave  -2  spendle-config     TLS issuer, secret store, the Kubernetes secrets
  wave  -1  spendle-keycloak   sign-in: the Spendle Keycloak image (optional)
  wave   0  spendle-bk         Spendle backend
  wave   1  spendle-web        Spendle web workspace
```

Not included, because they hold your data and you run them yourself: **PostgreSQL**, the
**document bucket** and your **secret manager**.

**How to read this guide:** start with [Before you start](#before-you-start). It tells you
which settings your cluster needs. Every step after it ends with a **Check** you can run before
you move on.

## Before you start

### Six questions about your cluster

Each answer tells you what to put in `spendle.yaml` in step 4. Run the commands with `kubectl`
pointed at the target cluster.

| # | Question | How to check | If yes |
| --- | --- | --- | --- |
| 1 | Is Argo CD installed in a namespace **other than** `argocd`? | `kubectl get deploy -A \| grep argocd-server` | Set `argocd.namespace: <that namespace>`, and run step 5 with `ARGOCD_NAMESPACE=<that namespace>` |
| 2 | Does the namespace `spendle` already exist and hold something else? | `kubectl get all -n spendle` | Pick another namespace and set `namespace: <name>`. Don't share it with other applications: Argo CD prunes what it doesn't own |
| 3 | Does the cluster already have an ingress controller? | `kubectl get ingressclass` | Set `ingressNginx.enabled: false` and `ingress.className: <your class>` |
| 4 | Does the cluster already run cert-manager? | `kubectl get crd certificates.cert-manager.io` | Set `certManager.enabled: false` |
| 5 | Does a ClusterIssuer named `letsencrypt-prod` (or the name you want) already exist? | `kubectl get clusterissuer` | Set `tls.clusterIssuer: <its name>` and `tls.createAcmeIssuer: false`. Otherwise Spendle takes it over and changes it for every application that uses it |
| 6 | Does the cluster already run External Secrets? | `kubectl get crd externalsecrets.external-secrets.io` | Set `externalSecrets.enabled: false` |

> **Shared cluster?** If other teams use the cluster, answers 3 to 6 are usually *yes*. A second
> copy of ingress-nginx, cert-manager or External Secrets next to an existing one breaks both.

Then choose how Spendle gets its secrets:

| You have | Path | Setting |
| --- | --- | --- |
| AWS Secrets Manager, Azure Key Vault, Google Secret Manager | [With a secret manager](#with-a-secret-manager): External Secrets copies the entries into Kubernetes and refreshes them | `secrets.externalSecrets: true` |
| HashiCorp Vault or OpenBao | [Without a secret manager](#without-a-secret-manager), for now: this template version reads each Vault entry as a whole JSON document, so the values come out wrong | `secrets.externalSecrets: false` |
| No secret manager | [Without a secret manager](#without-a-secret-manager): a script creates the Kubernetes secrets once | `secrets.externalSecrets: false` |

### What MTD provides

Request these from [contact@mtdtechnology.net](mailto:contact@mtdtechnology.net?subject=Spendle%20deployment)
before you start:

| Item | Where it goes |
| --- | --- |
| A read-only account for the private image registry `ghcr.io` | `registry-username`, `registry-password` |
| The approved versions of `spendle-bk`, `spendle-web` and `spendle-keycloak`. Each image has its own | `versions` in `spendle.yaml` |
| The provisioning signing key, matching the key built into the Spendle mobile apps. Use it exactly as you receive it | `provisioning-signing-private-key` |
| An exchange-rate service token | `fx-api-token` |
| Your licence and the licensing service URL | `licensing.url` in `spendle.yaml` |
| Optional: the AI receipt-scanning service URL | `aiReceiptScan.baseUrl` in `spendle.yaml` |

### Network access

Check this first if your cluster can't reach the internet freely.

| From | To | Why |
| --- | --- | --- |
| Argo CD | Your copy of this repository | Reads `spendle.yaml` and the charts |
| Argo CD | `kubernetes.github.io`, `charts.jetstack.io`, `charts.external-secrets.io` | Only for the components you keep enabled (questions 3, 4 and 6) |
| Every node | `ghcr.io` | Pulls the Spendle images |
| Spendle backend | `fx.claimit.app` and the licensing service URL | Exchange rates and licence check |
| Spendle backend and web workspace | The sign-in host (`hosts.auth`), over HTTPS | They validate sign-ins against Keycloak's public address. Its certificate must be one they trust: with an internal CA, ask MTD before you start |

**On your machine:** `kubectl`, `git`, `openssl`, `helm` 3 and `yq` 4.

## Step by step

### 1. Make your copy

1. Click **Use this template** on GitHub, or clone this repository and push it to your own
   Git server. Keep your copy **private**: it describes your infrastructure. It never contains
   passwords or keys.
2. To receive template updates later, keep this repository as a second remote:

   ```bash
   git remote add template https://github.com/mtdtechnology-net/spendle-deployment-template.git
   ```

3. If your copy is private, add it to Argo CD under **Settings → Repositories**. Use the same
   URL you will put in `gitops.repoURL` in step 4, HTTPS or SSH, not a mix of the two.

**Check:** the repository shows **Successful** under Settings → Repositories.

### 2. Prepare the infrastructure

1. **Kubernetes** 1.29 or later, with `kubectl` access that can create cluster-wide resources,
   and **Argo CD**.
2. **PostgreSQL** 14 or later, reachable from the cluster, with two databases and accounts:

   ```sql
   CREATE USER spendle WITH PASSWORD '...';
   CREATE DATABASE spendle OWNER spendle;
   CREATE USER keycloak WITH PASSWORD '...';
   CREATE DATABASE keycloak OWNER keycloak;
   ```

   Spendle and Keycloak create their tables themselves. **The server must accept TLS
   connections**: Keycloak connects with `sslmode=require` by default. A server without TLS is
   fine only for a test, with `database.sslMode: disable`.
3. **A private bucket for documents**, created before the first start:
   - **Amazon S3**: give the backend an IAM role (EKS Pod Identity or IRSA).
   - **An S3-compatible store** (Ceph RGW, Garage, MinIO…): create an access key limited to the bucket.
   - **Google Cloud Storage**: use a service-account key or Workload Identity.

   The backend needs `s3:GetObject`, `PutObject`, `DeleteObject` and `ListBucket` on the bucket only.
   See [Document storage](https://spendle.mtdtechnology.net/docs/storage). Azure Blob Storage is not supported yet.
4. **Three hostnames** in your DNS: the web workspace, the API and sign-in, e.g.
   `spendle.acme.com`, `api.spendle.acme.com` and `auth.spendle.acme.com`. Phones must reach
   the API and sign-in hosts. A wildcard record covers one level only: `*.acme.com` covers
   `spendle-api.acme.com`, not `api.spendle.acme.com`.
5. If you chose that path: **a secret manager** that External Secrets supports.

**Check:** you can connect to both databases with their own accounts, and the bucket exists.

### 3. Store the secrets

Follow **one** of the two paths you chose in [Before you start](#before-you-start).

#### With a secret manager

Create these entries. Generate the random ones with `openssl rand -hex 32`.

| Entry | Content |
| --- | --- |
| `spendle-db-password` | Password of the `spendle` database account |
| `keycloak-db-password` | Password of the `keycloak` database account |
| `spendle-client-secret` | Random. Secret of the `spendle-client` Keycloak client |
| `spendle-admin-client-secret` | Random. Secret of the `spendle-admin` Keycloak client |
| `spendle-service-client-secret` | Random. Secret of the `spendle-service` Keycloak client |
| `nextauth-secret` | Random. Encrypts web sessions |
| `keycloak-admin-password` | Random. Temporary Keycloak administrator `kc-admin` |
| `provisioning-signing-private-key` | From MTD |
| `fx-api-token` | From MTD |
| `registry-username`, `registry-password` | From MTD |
| `s3-access-key-id`, `s3-secret-access-key` | S3 storage with access keys only |
| `gcs-credentials-json` | Google Cloud Storage with a key file only |

Store each entry as **a single plain value**, not as a JSON document or key/value pairs. In AWS
Secrets Manager, choose *Other type of secret* and the *Plaintext* tab.

If your entries have other names or paths, map them in `secrets.keys`, for example
`spendle-db-password: prod/spendle/db-password`.

The secret manager must also let External Secrets read these entries: an IAM role for AWS, a
managed identity for Azure, a service account for Google. External Secrets runs as the service
account `external-secrets` in the namespace `external-secrets`. The
[reference architectures](https://spendle.mtdtechnology.net/docs/architecture) show the setup.

> Keycloak reads the three client secrets **only on its first start**, when it creates the
> realm. To change one later, change it in the Keycloak admin console and in the secret
> manager together.

**Check:** reading an entry back from the secret manager shows the bare value.

#### Without a secret manager

[`scripts/create-secrets.sh`](scripts/create-secrets.sh) creates the Kubernetes secrets
directly. It generates the random values itself, keeps existing values when run again, and
prints nothing secret.

1. Write the values you have into a file **outside** your copy of the repository, so they never
   reach Git or your shell history:

   ```bash
   cat > ~/spendle-secrets.env <<'EOF'
   SPENDLE_DB_PASSWORD=...
   KEYCLOAK_DB_PASSWORD=...
   REGISTRY_USERNAME=...
   REGISTRY_PASSWORD=...
   FX_API_TOKEN=...
   PROVISIONING_SIGNING_PRIVATE_KEY=...
   S3_ACCESS_KEY_ID=...
   S3_SECRET_ACCESS_KEY=...
   EOF
   chmod 600 ~/spendle-secrets.env
   ```

   Leave out the two `S3_` lines if the backend uses a cloud identity (`storage.useIamRole: true`).
   For Google Cloud Storage with a key file, add `GCS_CREDENTIALS_FILE=/path/to/key.json` instead.
2. Run the script. If Spendle doesn't go into the namespace `spendle` (question 2), change
   `NAMESPACE`:

   ```bash
   set -a; . ~/spendle-secrets.env; set +a
   NAMESPACE=spendle ./scripts/create-secrets.sh
   ```

3. Back the secrets up, e.g. `kubectl -n spendle get secrets -o yaml > spendle-secrets-backup.yaml`,
   and keep the backup somewhere safe: without them you can't rebuild the cluster from Git.
   Then delete `~/spendle-secrets.env`.

**Check:** `kubectl -n spendle get secrets` lists `spendle-bk-runtime-env`,
`spendle-web-runtime-env`, `spendle-registry`, `keycloak-env`, and `spendle-bk-s3` if you use
S3 keys.

### 4. Configure

Your configuration is one file, `spendle.yaml`, at the root of the repository.

1. Copy the example closest to your setup over it:

   ```bash
   cp examples/aws.yaml spendle.yaml        # or azure.yaml, on-premise.yaml
   ```

   | Example | Database | Documents | Secrets | Certificates |
   | --- | --- | --- | --- | --- |
   | [`aws.yaml`](examples/aws.yaml) | RDS for PostgreSQL | Amazon S3 with an IAM role | AWS Secrets Manager | Let's Encrypt |
   | [`azure.yaml`](examples/azure.yaml) | PostgreSQL Flexible Server | An S3-compatible store in the cluster | Azure Key Vault | Let's Encrypt |
   | [`on-premise.yaml`](examples/on-premise.yaml) | Your PostgreSQL | Your S3-compatible store | HashiCorp Vault: replace with `secrets.externalSecrets: false` | Your internal CA |

2. Replace **every** example value, then add the settings from your answers in
   [Before you start](#before-you-start). Anything you leave out keeps its default from
   [`charts/spendle-platform/values.yaml`](charts/spendle-platform/values.yaml), which describes
   every setting. The ones you will use are under [Settings](#settings).

   A complete file for a shared on-premise cluster without a secret manager:

   ```yaml
   gitops:
     repoURL: https://git.acme.internal/platform/spendle-deployment.git
     targetRevision: main
   namespace: spendle                 # question 2
   argocd:
     namespace: argocd                # question 1
   hosts:
     web: spendle.acme.com
     api: api.spendle.acme.com
     auth: auth.spendle.acme.com
   companyName: Acme
   versions:                          # from MTD
     spendleBk: "x.y.z"
     spendleWeb: "x.y.z"
     keycloak: "x.y.z"
   licensing:
     url: https://...                 # from MTD
   database:
     host: postgres.acme.internal
   storage:
     provider: s3
     s3:
       bucket: spendle-documents
       endpoint: https://s3.acme.internal
       pathStyle: true
   secrets:
     externalSecrets: false
   tls:
     clusterIssuer: letsencrypt-prod  # question 5: an issuer that already exists
     createAcmeIssuer: false
   ingress:
     className: nginx                 # question 3
   ingressNginx:
     enabled: false
   certManager:
     enabled: false
   externalSecrets:
     enabled: false
   ```

3. Check the file:

   ```bash
   ./scripts/validate.sh        # needs helm 3 and yq 4
   grep -n acme spendle.yaml    # must print nothing
   ```

   `validate.sh` renders every component with the values Argo CD will use, so typing mistakes
   and missing settings show up before anything reaches the cluster. It can't tell whether a
   value is still an example, so the `grep` catches those.
4. Commit and push:

   ```bash
   git add spendle.yaml && git commit -m "Configure Spendle" && git push
   ```

**Check:** `validate.sh` ends with `== spendle.yaml` and no error, and the push reached the
branch in `gitops.targetRevision`.

### 5. Deploy

```bash
./bootstrap/install.sh
```

If Argo CD isn't in `argocd` (question 1), run `ARGOCD_NAMESPACE=<its namespace> ./bootstrap/install.sh`.

The script checks your configuration, then enables health checks for Argo CD Applications so
each wave waits for the previous one, and creates the root `spendle` Application. The health
check is a setting in `argocd-cm`: it applies to **every** Application in that Argo CD, so other
app-of-apps there also start waiting for their children.

Argo CD does the rest. Follow it with:

```bash
kubectl -n argocd get applications -w
```

**Check:** every Application ends up **Synced** and **Healthy**. Until DNS points at the
cluster (step 6), the ingresses have no certificates yet; that's expected.

### 6. Point DNS at the cluster

Find the external address of your ingress controller. If this template installed ingress-nginx:

```bash
kubectl -n ingress-nginx get svc ingress-nginx-controller \
  -o jsonpath='{.status.loadBalancer.ingress[0].ip}{.status.loadBalancer.ingress[0].hostname}'
```

With an existing controller, look for its `LoadBalancer` service: `kubectl get svc -A | grep LoadBalancer`.

Create the three DNS records for that address. If a proxy or NAT sits in front of the cluster,
point them at its public address instead. Certificates are issued once the names resolve.

**Check:** the three hosts open over HTTPS with a valid certificate, and
`kubectl -n spendle get certificates` shows them all **Ready**.

### 7. Create the first Spendle administrator

1. Get the password of the temporary administrator `kc-admin`: the `keycloak-admin-password`
   entry, or, without a secret manager:

   ```bash
   kubectl -n spendle get secret keycloak-env -o jsonpath='{.data.KC_BOOTSTRAP_ADMIN_PASSWORD}' | base64 -d
   ```

2. Open `https://<hosts.auth>/admin` and sign in as `kc-admin`. In the `master` realm, create a
   permanent administrator for yourself, with a strong password and two-factor authentication.
   Sign in with it, then **delete `kc-admin`**.
3. Switch to the **spendle** realm → **Users** → **Add user**. Fill in the username, email,
   first and last name.
4. On **Attributes**, add `role` = `ADMIN`. No Attributes tab? Open **Realm settings** →
   **General** and set **Unmanaged attributes** to *Only administrators can view and edit*.
5. On **Credentials**, set a temporary password.
6. Sign in at `https://<hosts.web>`. Spendle asks for the rest of the profile on the first sign-in.

Administrators then create everyone else from the Spendle web workspace. To let people sign
in with their company account instead, add your identity provider to the `spendle` realm; see
[Identity with Keycloak](https://spendle.mtdtechnology.net/docs/keycloak).

**Check:** you're signed in to the web workspace and see the admin pages.

### 8. Check it works

1. All Applications are **Synced** and **Healthy**: `kubectl -n argocd get applications`.
2. The three hosts open over HTTPS with a valid certificate.
3. As the administrator, open the user list in the web workspace. A `401` error here means
   Keycloak's admin API refused the backend; check `spendle-admin-client-secret`.
4. Open the provisioning page, scan the QR code with the Spendle app and sign in.
5. Create a request with an attachment, open the attachment, then delete the request.

Then go through the [Security checklist](#security-checklist) before you let users in.

## Settings

The settings you will use in `spendle.yaml`. Every setting, with its default and a comment,
is in [`charts/spendle-platform/values.yaml`](charts/spendle-platform/values.yaml).

| Setting | Description | Default |
| --- | --- | --- |
| `gitops.repoURL`, `gitops.targetRevision` | Your copy of this repository and the branch Argo CD follows | —, `main` |
| `namespace` | Namespace of Spendle, Keycloak and their secrets | `spendle` |
| `argocd.namespace` | Namespace where Argo CD runs | `argocd` |
| `hosts.web`, `hosts.api`, `hosts.auth` | The three public hostnames | — |
| `companyName` | Shown in, and signed into, the mobile provisioning QR code | — |
| `versions.spendleBk`, `versions.spendleWeb`, `versions.keycloak` | Image versions approved by MTD | — |
| `licensing.url` | Licensing service URL from MTD | — |
| `database.host`, `database.port` | PostgreSQL server | —, `5432` |
| `database.sslMode` | Keycloak's connection to PostgreSQL: `require`, `verify-full`, or `disable` for tests only | `require` |
| `storage.provider` | `s3` or `gcs` | `s3` |
| `storage.s3.bucket`, `.endpoint`, `.region`, `.pathStyle` | Endpoint empty for Amazon S3; `pathStyle: false` for Amazon S3, `true` for most S3-compatible stores | —, empty, `us-east-1`, `true` |
| `storage.useIamRole` | `true` to use the backend's cloud identity instead of stored keys | `false` |
| `secrets.externalSecrets` | `true` to copy secrets from a secret manager, `false` to create them with the script | `true` |
| `secrets.store` | Your secret manager, as an External Secrets ClusterSecretStore provider. Empty: you create the ClusterSecretStore `spendle-secrets` yourself | empty |
| `secrets.keys`, `secrets.refreshInterval` | Your names for the entries; how often External Secrets copies them | —, `1h` |
| `tls.clusterIssuer` | cert-manager ClusterIssuer for all three certificates. Empty: you provide the TLS secrets `spendle-web-tls`, `spendle-bk-tls` and `keycloak-tls` | `letsencrypt-prod` |
| `tls.createAcmeIssuer`, `tls.acmeEmail` | `true` creates `tls.clusterIssuer` as a Let's Encrypt issuer; `false` uses one that exists | `true` |
| `ingress.className`, `ingress.annotations` | Your ingress class, and annotations added to all three ingresses | `nginx` |
| `aiReceiptScan.baseUrl` | AI receipt scanning, a separate service from MTD. Empty: Spendle runs without it | empty |
| `ingressNginx`, `certManager`, `externalSecrets` | `enabled: false` to use what your cluster already has; `values` to override that chart | `enabled: true` |
| `keycloak.enabled`, `keycloak.externalIssuer` | `false` plus your issuer URL to use your own Keycloak: import the Spendle realm first, see [Identity with Keycloak](https://spendle.mtdtechnology.net/docs/keycloak) | `true` |
| `spendleBk.values`, `spendleWeb.values`, `keycloak.values` | Override any value of these charts, e.g. `replicaCount: 2` | — |
| `syncPolicy` | Sync settings of every child Application. `automated: null` to approve each sync by hand | automated, with prune and self-heal |

With your own Keycloak and no secret manager, run `create-secrets.sh` with `KEYCLOAK=false` and
set `SPENDLE_CLIENT_SECRET`, `SPENDLE_ADMIN_CLIENT_SECRET` and `SPENDLE_SERVICE_CLIENT_SECRET`
to the secrets of the clients in your Keycloak.

## Day 2

- **Upgrade Spendle**: back up PostgreSQL and read the release notes from MTD. Then change
  `versions`, commit, push. Database changes are not undone by a rollback.
- **Roll back**: revert the commit and push. Argo CD returns to the previous versions.
- **Change a setting**: edit `spendle.yaml`, run `./scripts/validate.sh`, commit, push.
- **Get template updates**: `git fetch template`, read the changes with
  `git diff HEAD template/main`, then `git merge template/main`. Your changes are only in
  `spendle.yaml`, so merges stay simple.
- **Rotate a secret**: with a secret manager, update the entry; External Secrets copies it
  within `secrets.refreshInterval`. Without one, edit the Kubernetes secret. Then restart the
  pod, e.g. `kubectl -n spendle rollout restart deploy/spendle-bk`.

**Protect the branch Argo CD follows** and require a review for every change, template updates
included: whoever can change it can change what runs in your cluster.

## Troubleshooting

The commands use the default namespaces `argocd` and `spendle`; use yours if you changed them.

| Symptom | Check |
| --- | --- |
| A component stays **Progressing** | `kubectl -n spendle get pods`, then `kubectl -n spendle describe pod <name>`. Argo CD keeps retrying failed syncs for about half an hour |
| `ImagePullBackOff` | The registry account (`registry-username`, `registry-password`) and `versions` |
| `CreateContainerConfigError` | A Kubernetes secret is missing. With a secret manager, `kubectl -n spendle get externalsecrets` shows which entry couldn't be read. Without one, run step 3 again |
| Keycloak restarts and its log mentions SSL or `sslmode` | Your PostgreSQL server doesn't accept TLS. Enable it, or for a test set `database.sslMode: disable` |
| Database connections or sign-ins fail although the values look right | An entry holds a JSON document instead of a bare value. See [With a secret manager](#with-a-secret-manager) |
| No certificate | The DNS records, then `kubectl get certificates -A` and `kubectl describe challenge -A` |
| An existing ClusterIssuer changed after the deployment | Spendle took it over. Set `tls.createAcmeIssuer: false` (question 5) |
| Sign-in redirects fail | The three hostnames must match DNS exactly. Keycloak saves the redirect URIs on its first start |
| `401` in the user list | The `spendle-admin` client secret differs between Keycloak and the backend |
| Uploads fail | The bucket name, endpoint and permissions; the backend log shows the reason at startup. See [Document storage](https://spendle.mtdtechnology.net/docs/storage) |

## Security checklist

- [ ] `kc-admin` is deleted, and your own Keycloak administrator uses two-factor authentication.
- [ ] The Keycloak admin console answers at `https://<hosts.auth>/admin`, like the login pages.
      If your ingress controller or firewall can limit `/admin` to your administrators' networks,
      do it.
- [ ] Your copy is private, and the branch Argo CD follows is protected and needs a review. The
      Argo CD project `spendle` may create cluster-wide resources, so a change to that branch can
      change anything in the cluster.
- [ ] **Shared cluster:** the ClusterSecretStore created from `secrets.store` can be used from
      every namespace. Limit it to Spendle's namespace: leave `secrets.store` empty and create the
      store yourself, with a condition:

      ```yaml
      apiVersion: external-secrets.io/v1
      kind: ClusterSecretStore
      metadata:
        name: spendle-secrets
      spec:
        conditions:
          - namespaces: [spendle]
        provider:
          # the same content you would put in secrets.store
      ```

- [ ] Without a secret manager: the secrets backup is stored safely and `~/spendle-secrets.env`
      is deleted.
- [ ] If this template installed ingress-nginx: plan the move to a maintained ingress controller
      (see below).

## Good to know

- **ingress-nginx is end-of-life.** Its upstream project was archived in March 2026 and gets
  no more security fixes. It is the default because it works everywhere. If your cluster has
  another ingress controller, set `ingressNginx.enabled: false` and `ingress.className`.
  Then put that controller's settings in `ingress.annotations`.
- **Argo CD reverts changes made by hand.** Every Application syncs automatically, with pruning
  and self-healing. To approve each sync yourself, set `syncPolicy.automated: null`.
- **Helm without Argo CD**: the same charts can be installed with Helm directly; see
  [Deploy with Helm](https://spendle.mtdtechnology.net/docs/deployment).

## Layout

```
spendle.yaml               your configuration
bootstrap/
  root-app.yaml            the root Application
  argocd-app-health.yaml   Argo CD setting: health of child Applications
  install.sh               applies both, using gitops.repoURL from spendle.yaml
charts/
  spendle-platform/        the app-of-apps; values.yaml holds every setting and its default
  spendle-config/          TLS issuer, secret store and ExternalSecrets
  spendle-keycloak/        Keycloak with the Spendle realm and theme
  spendle-bk/              Spendle backend
  spendle-web/             Spendle web workspace
examples/                  aws.yaml, azure.yaml, on-premise.yaml
scripts/
  validate.sh              renders everything with your values
  create-secrets.sh        Kubernetes secrets without a secret manager
```

## Support

Contact [contact@mtdtechnology.net](mailto:contact@mtdtechnology.net). When reporting a
problem, include the output of `kubectl -n argocd get applications` and the logs of the failing
pod. **Never** include passwords, keys or tokens.
