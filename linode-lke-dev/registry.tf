locals {
  registry_host = coalesce(var.registry_host, "registry.${var.domain}")
}

# ------------------------------------------------------- Docker Registry
# Official "registry" image (docker.io/library/registry). No auth is configured.
resource "kubernetes_namespace_v1" "registry" {
  metadata { name = "registry" }
  depends_on = [linode_lke_cluster.dev]
}

resource "kubernetes_persistent_volume_claim_v1" "registry" {
  metadata {
    name      = "registry-data"
    namespace = kubernetes_namespace_v1.registry.metadata[0].name
  }
  spec {
    access_modes       = ["ReadWriteOnce"]
    storage_class_name = "linode-block-storage"
    resources {
      requests = { storage = var.registry_storage_size }
    }
  }
  # Block storage is WaitForFirstConsumer; the claim only binds once the pod is scheduled.
  wait_until_bound = false
}

resource "kubernetes_deployment_v1" "registry" {
  metadata {
    name      = "registry"
    namespace = kubernetes_namespace_v1.registry.metadata[0].name
    labels    = { app = "registry" }
  }
  spec {
    replicas = 1
    # RWO volume: stop the old pod before the new one attaches the volume.
    strategy {
      type = "Recreate"
    }
    selector {
      match_labels = { app = "registry" }
    }
    template {
      metadata {
        labels = { app = "registry" }
      }
      spec {
        container {
          name  = "registry"
          image = "registry:3.1.2"
          port {
            name           = "http"
            container_port = 5000
          }
          env {
            name  = "REGISTRY_STORAGE_FILESYSTEM_ROOTDIRECTORY"
            value = "/var/lib/registry"
          }
          volume_mount {
            name       = "data"
            mount_path = "/var/lib/registry"
          }
          readiness_probe {
            http_get {
              path = "/v2/"
              port = "http"
            }
            initial_delay_seconds = 5
            period_seconds        = 10
          }
        }
        volume {
          name = "data"
          persistent_volume_claim {
            claim_name = kubernetes_persistent_volume_claim_v1.registry.metadata[0].name
          }
        }
      }
    }
  }
  timeouts {
    create = "10m"
  }
}

resource "kubernetes_service_v1" "registry" {
  metadata {
    name      = "registry"
    namespace = kubernetes_namespace_v1.registry.metadata[0].name
  }
  spec {
    selector = { app = "registry" }
    port {
      name        = "http"
      port        = 80
      target_port = "http"
    }
  }
}

resource "kubernetes_ingress_v1" "registry" {
  metadata {
    name      = "registry"
    namespace = kubernetes_namespace_v1.registry.metadata[0].name
    annotations = {
      "cert-manager.io/cluster-issuer" = var.cert_issuer
    }
  }
  spec {
    ingress_class_name = "traefik"
    tls {
      hosts       = [local.registry_host]
      secret_name = "registry-tls"
    }
    rule {
      host = local.registry_host
      http {
        path {
          path      = "/"
          path_type = "Prefix"
          backend {
            service {
              name = kubernetes_service_v1.registry.metadata[0].name
              port {
                number = 80
              }
            }
          }
        }
      }
    }
  }
}

resource "linode_domain_record" "registry" {
  domain_id   = data.linode_domain.zone.id
  name        = trimsuffix(local.registry_host, ".${var.domain}")
  record_type = "A"
  target      = local.traefik_lb_ip
  ttl_sec     = 300
}
