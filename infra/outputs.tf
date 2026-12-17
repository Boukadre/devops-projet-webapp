output "public_ip" {
  description = "IP publique du load balancer"
  value       = azurerm_public_ip.pip.ip_address
}

output "private_ips" {
  description = "IP privees des VM"
  value       = local.vms
}
