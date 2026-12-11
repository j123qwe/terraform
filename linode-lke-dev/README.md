# Linode LKE dev cluster

3 x g6-standard-2 (2 vCPU / 4GB / 80GB), latest GA K8s, non-HA control plane, no control-plane ACL.
Kubeconfig is written to `./kubeconfig-<label>.yaml` (mode 0600).

```sh
# Token (PAT with LKE, Linodes, Firewalls, NodeBalancers and Domains read/write) - pick one:
cp .env.example .env && chmod 600 .env && $EDITOR .env   # file (default ./.env)
# export LINODE_TOKEN=<token>                            # or env var
cp terraform.tfvars.example terraform.tfvars   # optional
terraform init
terraform apply

export KUBECONFIG=$(terraform output -raw kubeconfig_path)
kubectl get nodes

terraform destroy
```

Use a different secrets file with `-var env_file=~/.secrets/linode.env` (or `env_file` in tfvars).
The .env file wins over the env var when it contains LINODE_TOKEN.

Note: the kubeconfig contents also live in Terraform state - keep the state file private.

## Firewalls

Traefik's LoadBalancer service provisions a NodeBalancer with TCP ports 80 and
443. No Cloud Firewall is attached to the NodeBalancer; its configured listeners
determine which ports accept connections.

The Linode Cloud Firewall Controller manages a separate firewall for the workers,
including nodes added or recycled after deployment. Its pinned default rules allow
LKE's private control-plane, DNS, Calico and NodeBalancer traffic, and public
ICMP; other unsolicited inbound traffic is dropped. TCP 9098 from
`192.168.128.0/17` is additionally allowed for LKE health checks. Outbound traffic
is allowed. NodePort services are not directly accessible from the internet; use
the NodeBalancer. The controller uses the LKE-managed `kube-system/linode`
credentials, not the Terraform token. This does not restrict the managed
Kubernetes API: its control-plane ACL remains disabled.

After applying, confirm the `cloud-firewall-controller` deployment is ready,
the `kube-system/primary` CloudFirewall has an ID, and the corresponding Linode
firewall lists every worker. Verify the Traefik NodeBalancer exposes only ports
80 and 443; test HTTP, HTTPS, and cluster health. Recheck after a node recycle.
Existing firewalls on worker nodes can
conflict: inspect them before applying. Controller reconciliation is asynchronous,
so new nodes are not protected until they are attached. A ready Helm deployment
alone does not prove that reconciliation succeeded; inspect controller logs and
the Linode firewall devices if verification fails.

Before destroying the cluster, record the worker firewall ID. The controller
owns that firewall outside Terraform state; after destroy, verify it was removed
and delete it manually if it remains. Removing the controller or its CRD may
leave the firewall or a finalizer behind, so check both when uninstalling.

## Container logging

Terraform installs Grafana Alloy (chart 1.16.0 / app v1.22.0) and VictoriaLogs
(chart 0.13.14 / app v1.55.0) into `monitoring`, alongside kube-prometheus-stack.
Both services are cluster-internal; no additional ingress or NodeBalancer is created.

- **Alloy** runs as a DaemonSet on every worker, including tainted workers. It
  discovers only pods on its own node, reads `/var/log/pods` through a read-only
  `/var/log` mount, and parses CRI timestamps, stdout/stderr, and partial lines.
  Logs carry `cluster`, `namespace`, `pod`, `container`, `node`, `app` (when labeled),
  and `stream` fields. No namespaces are excluded, including `kube-system` and
  `monitoring`; init-container files are included while their pods are discoverable.
  Applications need no sidecars or logging changes.
- **VictoriaLogs** runs one instance and stores logs on the RWO `victorialogs-data`
  PVC, with `retentionPeriod = "7d"`. Expiration uses VictoriaLogs' daily partition
  cleanup, so this is not an exact seven-day cutoff to the second.
- **Grafana** keeps Prometheus as its default datasource and gains the pinned
  `victoriametrics-logs-datasource` plugin (0.35.0) with datasource UID `victorialogs`.
  Plugin installation requires Grafana's pod to reach the Grafana plugin download
  service. Dashboards and the datasource are provisioned from code, so they survive
  Grafana pod replacement without requiring another PVC.

### Storage, retention, and reliability

`logs_storage_size` defaults to `50Gi`; `logs_storage_class` defaults to
`linode-block-storage`. Capacity does **not** guarantee seven days at arbitrary
ingestion rates. Size from measured daily *stored* data, multiplied by seven,
plus indexing/merge overhead and at least 30% free headroom. The initial 50 GiB
is a dev starting point, not a measured capacity commitment.

Watch the PVC usage and VictoriaLogs ingestion/disk metrics. Increase
`logs_storage_size` and apply before the volume fills; confirm the StorageClass
supports expansion. Do not shrink an existing PVC. No disk-size retention cap is
configured to silently evict logs before seven days; insufficient free space can
instead stop ingestion.

The default StorageClass deletes its Linode volume when the PVC is deleted,
including `terraform destroy`. Set `logs_storage_class =
"linode-block-storage-retain"` **before first deployment** if the volume should
survive deletion; retained volumes require manual recovery and cleanup and keep
incurring charges. An existing PVC's StorageClass cannot be changed in place.

Alloy's read positions live in the node-local `/var/lib/alloy` hostPath, not a
shared PVC: a DaemonSet cannot share an RWO block volume across workers. Alloy runs
as UID 0 to read root-owned files, but is not privileged, drops all capabilities,
and cannot escalate privileges. Its Kubernetes RBAC only reads pod/node metadata.

Positions survive collector pod replacement on the same node, but do not provide
a durable delivery queue. Bounded retries, collector crashes, long backend outages,
log rotation, and worker replacement can lose logs or cause duplicates. Old deleted
pods may no longer be discovered. This is a non-HA dev deployment, not an audit-grade
zero-loss archive. It does not collect application-only log files, node journals,
Kubernetes events, or LKE's managed control-plane logs. Restrict Grafana access:
container logs may contain sensitive data; no content redaction is configured.

### Dashboards and querying

Grafana automatically loads:

- **Kubernetes Container Logs**: namespace/pod/container/cluster and message regex
  filters, raw logs, stdout/stderr counts, Alloy retries/drops and worker coverage,
  and VictoriaLogs PVC usage. Text filters are regexes; `.*` means all.
- **VictoriaLogs - single-node**: upstream operational dashboard for ingestion,
  storage, queries, and resource use. Select the Prometheus datasource.

Use Grafana Explore with **VictoriaLogs**, not Loki: queries use **LogsQL**.
For example:

```text
namespace:="default" stream:="stderr"
namespace:="default" _msg:~"(?i)error"
```

### Apply and verify

```sh
terraform fmt -check
terraform validate
terraform plan                              # review all changes before applying
terraform apply
export KUBECONFIG=$(terraform output -raw kubeconfig_path)
kubectl -n monitoring get pods,pvc
kubectl -n monitoring rollout status daemonset/alloy
kubectl -n monitoring get servicemonitors
```

Local pipeline tests need Python 3.10+ and the pinned Alloy/VictoriaLogs release
binaries; they do not contact Kubernetes or read cluster credentials:

```sh
ALLOY_BIN=/path/to/alloy-linux-amd64 \
VICTORIALOGS_BIN=/path/to/victoria-logs-prod \
python3 -m unittest discover -s tests -p test_logging.py -v
```

These validate the Alloy configuration, exercise CRI stdout/stderr and partial
lines through VictoriaLogs, check read positions after a collector restart, run
dashboard LogsQL queries, and check acceptance/rejection around seven-day retention.

Verify `victorialogs-data` is Bound, Alloy's desired/ready counts match the workers,
and Prometheus Targets shows both Alloy and VictoriaLogs as UP. In Grafana, check
the VictoriaLogs datasource connection and both dashboards.

For a live smoke test, run a temporary DaemonSet in a test namespace with worker
tolerations, emitting a unique token to both stdout and stderr, plus an init
container emitting a third token. Confirm the tokens from **each worker** in the
log dashboard, including `stream` and Kubernetes metadata. Replace an Alloy pod
and emit a new token to verify collection resumes on that worker. Remove only
the test workload/namespace afterward. Repeat with a short-lived pod in another
namespace to check namespace coverage; do not expect logs already rotated away
before Alloy installation to be recovered.

## OpenDirectory LDAP Configuration

The cluster is configured to use OpenDirectory for LDAP authentication. Configure your OpenDirectory server details:

- `ldap_fqdn`: The FQDN of your OpenDirectory LDAP server (e.g., `ldap.example.com`)
- `ldap_user`: The bind user DN for your OpenDirectory (e.g., `uid=serviceaccount,ou=users,dc=example,dc=com`)
- `ldap_password`: The bind password for the OpenDirectory service account

These can be set in `terraform.tfvars` or in the `.env` file as environment variables:
```
LDAP_FQDN=ldap.example.com
LDAP_USER=uid=serviceaccount,ou=users,dc=example,dc=com
LDAP_PASSWORD=your-secure-password
```

