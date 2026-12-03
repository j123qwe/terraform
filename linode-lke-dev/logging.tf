locals {
  victorialogs_url = "http://victorialogs.monitoring.svc.cluster.local:9428"

  victorialogs_values = {
    server = {
      fullnameOverride = "victorialogs"
      replicaCount     = 1
      retentionPeriod  = "7d"
      persistentVolume = {
        enabled       = true
        existingClaim = kubernetes_persistent_volume_claim_v1.victorialogs.metadata[0].name
      }
      resources = {
        requests = { cpu = "250m", memory = "512Mi" }
        limits   = { cpu = "1", memory = "1Gi" }
      }
      service = { type = "ClusterIP" }
      ingress = { enabled = false }
      serviceMonitor = {
        enabled     = true
        extraLabels = { release = helm_release.monitoring.name }
      }
    }
    vector = { enabled = false }
    dashboards = {
      enabled = true
      labels  = { grafana_dashboard = "1" }
    }
  }

  alloy_values = {
    crds = { create = false }
    alloy = {
      configMap = {
        content = templatefile("${path.module}/templates/alloy.alloy.tftpl", {
          cluster_label = jsonencode(var.cluster_label)
          push_url      = jsonencode("${local.victorialogs_url}/insert/loki/api/v1/push")
        })
      }
      enableReporting = false
      storagePath     = "/var/lib/alloy"
      mounts = {
        varlog = true
        extra  = [{ name = "alloy-state", mountPath = "/var/lib/alloy" }]
      }
      # Node log files and the hostPath state directory are owned by root.
      securityContext = {
        runAsUser                = 0
        allowPrivilegeEscalation = false
        readOnlyRootFilesystem   = true
        capabilities             = { drop = ["ALL"] }
        seccompProfile           = { type = "RuntimeDefault" }
      }
      resources = {
        requests = { cpu = "100m", memory = "128Mi" }
        limits   = { cpu = "500m", memory = "256Mi" }
      }
    }
    controller = {
      type        = "daemonset"
      tolerations = [{ operator = "Exists" }]
      volumes = {
        extra = [{
          name     = "alloy-state"
          hostPath = { path = "/var/lib/alloy", type = "DirectoryOrCreate" }
        }]
      }
    }
    rbac = {
      # This chart concatenates both lists; an empty list produces invalid YAML.
      rules        = [{ apiGroups = [""], resources = ["pods"], verbs = ["get", "list", "watch"] }]
      clusterRules = [{ apiGroups = [""], resources = ["nodes"], verbs = ["get", "list", "watch"] }]
    }
    serviceMonitor = {
      enabled          = true
      additionalLabels = { release = helm_release.monitoring.name }
    }
  }
}

resource "kubernetes_persistent_volume_claim_v1" "victorialogs" {
  metadata {
    name      = "victorialogs-data"
    namespace = helm_release.monitoring.namespace
  }
  spec {
    access_modes       = ["ReadWriteOnce"]
    storage_class_name = var.logs_storage_class
    resources {
      requests = { storage = var.logs_storage_size }
    }
  }
  # LKE block storage binds only after its consumer is scheduled.
  wait_until_bound = false
}

resource "helm_release" "victorialogs" {
  name       = "victorialogs"
  namespace  = helm_release.monitoring.namespace
  repository = "https://victoriametrics.github.io/helm-charts/"
  chart      = "victoria-logs-single"
  version    = "0.13.14"
  timeout    = 900

  values = [yamlencode(local.victorialogs_values)]
}

resource "helm_release" "alloy" {
  name       = "alloy"
  namespace  = helm_release.monitoring.namespace
  repository = "https://grafana.github.io/helm-charts/"
  chart      = "alloy"
  version    = "1.16.0"
  timeout    = 900

  values     = [yamlencode(local.alloy_values)]
  depends_on = [helm_release.victorialogs]
}

resource "kubernetes_config_map_v1" "cluster_logs_dashboard" {
  metadata {
    name      = "grafana-cluster-logs"
    namespace = helm_release.monitoring.namespace
    labels    = { grafana_dashboard = "1" }
  }
  data = {
    "cluster-logs.json" = file("${path.module}/dashboards/cluster-logs.json")
  }
}
