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

## What MTD provides

| Item | Where it goes |
| --- | --- |
| A read-only registry account for the private Spendle images | Secret manager: `registry-username`, `registry-password` |
| The Spendle versions to run | `versions` in `spendle.yaml` |
| The provisioning signing key, matching the key built into the Spendle mobile apps | Secret manager: `provisioning-signing-private-key` |
| An exchange-rate service token | Secret manager: `fx-api-token` |
| Your licence and the licensing service URL | `licensing.url` in `spendle.yaml` |

Request them from [contact@mtdtechnology.net](mailto:contact@mtdtechnology.net?subject=Spendle%20deployment).

## Step by step

### 1. Make your copy

Click **Use this template** on GitHub (or clone this repository and push it to your own Git
server). Keep your copy **private**: it describes your infrastructure. It never contains
passwords or keys.

To receive template updates later, keep this repository as a second remote:

```bash
git remote add template https://github.com/mtdtechnology-net/spendle-deployment-template.git
```

### 2. Prepare the infrastructure

1. **Kubernetes** 1.29 or later, with `kubectl` access and **Argo CD** installed in namespace
   `argocd`. If your copy is private, add it to Argo CD (Settings → Repositories).
2. **PostgreSQL** 14 or later, reachable from the cluster, with two databases and accounts:

   ```sql
   CREATE USER spendle WITH PASSWORD '...';
   CREATE DATABASE spendle OWNER spendle;
   CREATE USER keycloak WITH PASSWORD '...';
   CREATE DATABASE keycloak OWNER keycloak;
   ```

   Spendle and Keycloak create their tables themselves.
3. **A private bucket for documents**:
   - **Amazon S3**: give the backend an IAM role (EKS Pod Identity or IRSA).
   - **An S3-compatible store** (Ceph RGW, MinIO, Garage…): create an access key limited to the bucket.
   - **Google Cloud Storage**: use a service-account key or Workload Identity.

   The backend needs `s3:GetObject`, `PutObject`, `DeleteObject` and `ListBucket` on the bucket only.
   See [Document storage](https://spendle.mtdtechnology.net/docs/storage). Azure Blob Storage is not supported yet.
4. **A secret manager** that External Secrets supports: AWS Secrets Manager, Azure Key Vault,
   HashiCorp Vault or OpenBao, Google Secret Manager and others. Without one, see
   [Secrets without a secret manager](#secrets-without-a-secret-manager).
5. **Three hostnames** in your DNS: the web workspace, the API and sign-in, e.g.
   `spendle.acme.com`, `api.spendle.acme.com` and `auth.spendle.acme.com`. Phones must reach
   the API and sign-in hosts.

### 3. Store the secrets

Create these entries in your secret manager. Generate the random ones with `openssl rand -hex 32`.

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

If your entries have other names or paths, map them in `secrets.keys`, for example
`spendle-db-password: prod/spendle/db-password`.

The three Keycloak client secrets are read by Keycloak **only on its first start**, when it
creates the realm. To change one later, change it in the Keycloak admin console and in the
secret manager together.

### 4. Configure

Your configuration is one file, `spendle.yaml`, at the root of the repository. Copy the
example closest to your setup over it, then replace every example value:

```bash
cp examples/aws.yaml spendle.yaml        # or azure.yaml, on-premise.yaml
```

The full list of settings, with comments, is in the default
[`charts/spendle-platform/values.yaml`](charts/spendle-platform/values.yaml); anything you leave
out of your file keeps that default. The examples show:

| Example | Database | Documents | Secrets | Certificates |
| --- | --- | --- | --- | --- |
| [`aws.yaml`](examples/aws.yaml) | RDS for PostgreSQL | Amazon S3 with an IAM role | AWS Secrets Manager | Let's Encrypt |
| [`azure.yaml`](examples/azure.yaml) | PostgreSQL Flexible Server | MinIO in the cluster | Azure Key Vault | Let's Encrypt |
| [`on-premise.yaml`](examples/on-premise.yaml) | Your PostgreSQL | Your S3-compatible store | HashiCorp Vault | Your internal CA |

Check the result, then commit and push:

```bash
./scripts/validate.sh        # needs helm 3 and yq 4
git commit -am "Configure Spendle" && git push
```

`validate.sh` renders every component with the values Argo CD will use, so mistakes show up
before anything reaches the cluster.

### 5. Deploy

```bash
./bootstrap/install.sh
```

It enables health checks for Argo CD Applications, so each wave waits for the previous one.
Then it creates the root `spendle` Application. Argo CD does the rest; follow it with:

```bash
kubectl -n argocd get applications -w
```

### 6. Point DNS at the cluster

```bash
kubectl -n ingress-nginx get svc ingress-nginx-controller \
  -o jsonpath='{.status.loadBalancer.ingress[0].ip}{.status.loadBalancer.ingress[0].hostname}'
```

Create the three DNS records for that address. Certificates are issued once the names resolve.

### 7. Create the first Spendle administrator

1. Open `https://<hosts.auth>/admin` and sign in as `kc-admin` with `keycloak-admin-password`.
   Create a permanent administrator for yourself in the `master` realm, then delete `kc-admin`.
2. Switch to the **spendle** realm → **Users** → **Add user**. Fill in the username, email,
   first and last name.
3. On **Attributes**, add `role` = `ADMIN`.
4. On **Credentials**, set a temporary password.
5. Sign in at `https://<hosts.web>`. Spendle asks for the rest of the profile on the first sign-in.

Administrators then create everyone else from the Spendle web workspace. To let people sign
in with their company account instead, add your identity provider to the `spendle` realm; see
[Identity with Keycloak](https://spendle.mtdtechnology.net/docs/keycloak).

### 8. Check it works

1. All Applications are **Synced** and **Healthy**: `kubectl -n argocd get applications`.
2. The three hosts open over HTTPS with a valid certificate.
3. As the administrator, open the user list in the web workspace. A `401` error here means
   Keycloak's admin API refused the backend; check `spendle-admin-client-secret`.
4. Open the provisioning page, scan the QR code with the Spendle app and sign in.
5. Create a request with an attachment, open the attachment, then delete the request.

## Day 2

- **Upgrade Spendle**: change `versions`, commit, push. Read the release notes from MTD first
  and back up PostgreSQL; database changes are not undone by a rollback.
- **Roll back**: revert the commit and push. Argo CD returns to the previous versions.
- **Get template updates**: `git fetch template && git merge template/main`. Your changes are
  only in `spendle.yaml`, so merges stay simple.
- **Change any chart value**: use the `values:` block of a component, e.g.
  `spendleBk.values.replicaCount: 2` or `keycloak.values.replicaCount: 2`.
- **Use what you already have**: switch off `ingressNginx`, `certManager`, `externalSecrets`
  or `keycloak` with `enabled: false`. With your own Keycloak, import the Spendle realm and set
  `keycloak.externalIssuer`; see [Identity with Keycloak](https://spendle.mtdtechnology.net/docs/keycloak).
- **Rotate a secret**: update it in the secret manager. External Secrets copies it within
  `secrets.refreshInterval`; then restart the pod, e.g.
  `kubectl -n spendle rollout restart deploy/spendle-bk`.

## Secrets without a secret manager

Set `secrets.externalSecrets: false`, then create the Kubernetes secrets once, from a machine
with `kubectl` access:

```bash
SPENDLE_DB_PASSWORD=... KEYCLOAK_DB_PASSWORD=... \
REGISTRY_USERNAME=... REGISTRY_PASSWORD=... \
FX_API_TOKEN=... PROVISIONING_SIGNING_PRIVATE_KEY=... \
S3_ACCESS_KEY_ID=... S3_SECRET_ACCESS_KEY=... \
./scripts/create-secrets.sh
```

It generates the random secrets, keeps existing values when run again, and prints nothing
secret. Back these secrets up: without them you can't rebuild the cluster.

## Good to know

- **ingress-nginx is end-of-life.** Its upstream project was archived in March 2026 and gets
  no more security fixes. It is the default because it works everywhere. If your cluster has
  another ingress controller, set `ingressNginx.enabled: false` and `ingress.className`.
  Then put that controller's settings in `ingress.annotations`.
- **AI receipt scanning** is a separate service from MTD. Without `aiReceiptScan.baseUrl`,
  Spendle runs without it.
- **The Spendle charts are in this repository** (`charts/spendle-bk`, `charts/spendle-web`,
  `charts/spendle-keycloak`), so Argo CD only needs access to your Git repository and the
  image registry.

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
