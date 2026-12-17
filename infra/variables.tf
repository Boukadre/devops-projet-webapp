variable "location" {
  description = "Region Azure"
  type        = string
  default     = "francecentral"
}

variable "my_ip" {
  description = "IP publique de l'admin, seule autorisee en SSH"
  type        = string
}

variable "ssh_public_key_path" {
  description = "Chemin de la cle publique SSH"
  type        = string
  default     = "~/.ssh/id_ed25519_azure_lab.pub"
}
