output "public_ip" {
  description = "IP publique de la VM"
  value       = azurerm_public_ip.pip.ip_address
}

output "ssh_command" {
  description = "Commande de connexion SSH"
  value       = "ssh azureuser@${azurerm_public_ip.pip.ip_address}"
}
