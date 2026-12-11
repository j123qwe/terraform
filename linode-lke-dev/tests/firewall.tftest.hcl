mock_provider "linode" {
  mock_data "linode_lke_versions" {
    defaults = {
      versions = [{ id = "1.34", tier = "standard" }]
    }
  }

  mock_resource "linode_lke_cluster" {
    defaults = {
      kubeconfig = "Y2x1c3RlcnM6CiAgLSBjbHVzdGVyOgogICAgICBzZXJ2ZXI6IGh0dHBzOi8vMTI3LjAuMC4xCiAgICAgIGNlcnRpZmljYXRlLWF1dGhvcml0eS1kYXRhOiBZMkU9CnVzZXJzOgogIC0gdXNlcjoKICAgICAgdG9rZW46IGZha2UK"
    }
  }

}

mock_provider "helm" {}
mock_provider "kubernetes" {
  mock_data "kubernetes_service_v1" {
    defaults = {
      status = [{
        load_balancer = [{
          ingress = [{ ip = "192.0.2.1", hostname = "" }]
        }]
      }]
    }
  }
}
mock_provider "random" {}
mock_provider "local" {}

variables {
  domain     = "example.com"
  acme_email = "test@example.com"
  env_file   = "./tests/no-such-env-file"
  dns_token  = "test-token"
}

run "firewall_configuration" {
  command = plan

  plan_options {
    target = [
      helm_release.traefik,
      helm_release.cloud_firewall_controller,
    ]
  }

  assert {
    condition     = !contains(keys(yamldecode(helm_release.traefik.values[0]).service.annotations), "service.beta.kubernetes.io/linode-loadbalancer-firewall-id")
    error_message = "Traefik must not request a NodeBalancer firewall."
  }

  assert {
    condition     = yamldecode(helm_release.cloud_firewall_controller.values[0]).firewall.inbound[0].ports == "9098" && yamldecode(helm_release.cloud_firewall_controller.values[0]).firewall.inbound[0].addresses.ipv4 == ["192.168.128.0/17"]
    error_message = "The worker controller must allow the LKE Prometheus health check only from the private LKE network."
  }
}
