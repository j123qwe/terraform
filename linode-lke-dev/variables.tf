variable "cluster_label" {
  description = "LKE cluster label"
  type        = string
  default     = "dev-lke"
}

variable "region" {
  description = "Linode region (linode-cli regions list)"
  type        = string
  default     = "us-ord" # Chicago
}

variable "node_type" {
  description = "Node plan. g6-standard-2 = Linode 4GB: 2 vCPU / 4GB RAM / 80GB disk"
  type        = string
  default     = "g6-standard-2"
}

variable "node_count" {
  description = "Number of worker nodes"
  type        = number
  default     = 3
}

variable "k8s_version" {
  description = "Pin a K8s version (e.g. \"1.34\"). Leave null to use the latest GA version LKE offers."
  type        = string
  default     = null
}

variable "kubeconfig_path" {
  description = "Where to write the kubeconfig locally. Defaults to ./kubeconfig-<label>.yaml"
  type        = string
  default     = null
}

variable "tags" {
  type    = list(string)
  default = ["dev", "terraform"]
}

variable "env_file" {
  description = "Path to a .env-style secrets file containing LINODE_TOKEN=<token>. Defaults to ./.env. If missing, the LINODE_TOKEN env var is used."
  type        = string
  default     = null
}

variable "domain" {
  description = "Linode-hosted DNS zone used for DNS-01 challenges and app hostnames (must already exist in Linode DNS)"
  type        = string
}

variable "acme_email" {
  description = "Email for the Let's Encrypt account (expiry notices)"
  type        = string
}

variable "cert_issuer" {
  description = "ClusterIssuer used for app certificates. Defaults to selfsigned (no ACME, untrusted); use letsencrypt-staging (untrusted, no rate limits) or letsencrypt-prod for ACME certificates."
  type        = string
  default     = "selfsigned"
}

variable "grafana_host" {
  description = "Grafana hostname; defaults to grafana.<domain>"
  type        = string
  default     = null
}

variable "registry_host" {
  description = "Docker Registry hostname; defaults to registry.<domain>"
  type        = string
  default     = null
}

variable "registry_storage_size" {
  description = "PVC size for Docker Registry image storage"
  type        = string
  default     = "50Gi"
}

variable "dns_token" {
  description = "Linode token (Domains read/write) for the cert-manager DNS-01 webhook. Only needed if LINODE_TOKEN is not in the .env file."
  type        = string
  default     = null
  sensitive   = true
}

variable "logs_storage_size" {
  description = "VictoriaLogs PVC capacity for seven-day retention; size from measured daily stored logs plus headroom"
  type        = string
  default     = "50Gi"

  validation {
    condition     = can(regex("^[1-9][0-9]*(Gi|Ti)$", var.logs_storage_size))
    error_message = "logs_storage_size must be a positive whole number of Gi or Ti (for example, 50Gi)."
  }
}

variable "logs_storage_class" {
  description = "StorageClass for VictoriaLogs; linode-block-storage deletes the volume when its PVC is deleted"
  type        = string
  default     = "linode-block-storage"

  validation {
    condition     = length(trimspace(var.logs_storage_class)) > 0
    error_message = "logs_storage_class must name an existing StorageClass."
  }
}

variable "ldap_fqdn" {
  description = "OpenDirectory LDAP server FQDN (e.g., ldap.example.com). Read from the LDAP_FQDN environment variable if set."
  type        = string
  default     = null
  sensitive   = false
}

variable "ldap_user" {
  description = "OpenDirectory LDAP bind user (e.g., uid=serviceaccount,ou=users,dc=example,dc=com). Read from the LDAP_USER environment variable if set."
  type        = string
  default     = null
  sensitive   = true
}

variable "ldap_password" {
  description = "OpenDirectory LDAP bind password. Read from the LDAP_PASSWORD environment variable if set."
  type        = string
  default     = null
  sensitive   = true
}
