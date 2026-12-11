resource "helm_release" "cloud_firewall_crd" {
  name       = "cloud-firewall-crd"
  namespace  = "kube-system"
  repository = "https://linode.github.io/cloud-firewall-controller"
  chart      = "cloud-firewall-crd"
  version    = "0.2.0"

  depends_on = [linode_lke_cluster.dev]
}

resource "helm_release" "cloud_firewall_controller" {
  name       = "cloud-firewall"
  namespace  = "kube-system"
  repository = "https://linode.github.io/cloud-firewall-controller"
  chart      = "cloud-firewall-controller"
  version    = "0.2.1"

  values = [yamlencode({
    firewall = {
      inbound = [{
        label       = "allow-prometheus-healthcheck"
        action      = "ACCEPT"
        description = "LKE Prometheus health check"
        protocol    = "TCP"
        ports       = "9098"
        addresses   = { ipv4 = ["192.168.128.0/17"] }
      }]
    }
  })]

  depends_on = [helm_release.cloud_firewall_crd]
}
