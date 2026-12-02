# Linode LKE dev cluster

3 x g6-standard-2 (2 vCPU / 4GB / 80GB), latest GA K8s, non-HA control plane, no control-plane ACL.
Kubeconfig is written to `./kubeconfig-<label>.yaml` (mode 0600).

```sh
# Token (PAT with LKE + Linodes read/write) - pick one:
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

