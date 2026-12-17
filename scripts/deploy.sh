#!/usr/bin/env bash
# Deploiement complet : Terraform (infra) puis Ansible (configuration).
# Prerequis : az login, ARM_SUBSCRIPTION_ID exporte, cle SSH chargee (ssh-add).
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
KEY="${SSH_KEY:-$HOME/.ssh/id_ed25519_azure_lab}"

: "${ARM_SUBSCRIPTION_ID:?exporter ARM_SUBSCRIPTION_ID (az account show --query id -o tsv)}"
export TF_VAR_my_ip="${TF_VAR_my_ip:-$(curl -fsS https://api.ipify.org)}"

FPR="$(ssh-keygen -lf "$KEY.pub" | awk '{print $2}')"
ssh-add -l 2>/dev/null | grep -q "$FPR" || { echo "Cle SSH non chargee : ssh-add $KEY" >&2; exit 1; }

echo "==> 1/4 Terraform : infrastructure"
terraform -chdir="$ROOT/infra" init -input=false
terraform -chdir="$ROOT/infra" apply -auto-approve -input=false
IP="$(terraform -chdir="$ROOT/infra" output -raw public_ip)"

echo "==> 2/4 Inventaire Ansible"
ssh-keygen -R "$IP" >/dev/null 2>&1 || true
printf '[web]\n%s ansible_user=azureuser ansible_ssh_private_key_file=%s ansible_ssh_common_args=%s\n' \
  "$IP" "$KEY" "'-o StrictHostKeyChecking=accept-new'" > "$ROOT/ansible/inventory.ini"

echo "==> 3/4 Attente de SSH"
for i in $(seq 1 30); do
  if ssh -i "$KEY" -o BatchMode=yes -o ConnectTimeout=5 -o StrictHostKeyChecking=accept-new "azureuser@$IP" true 2>/dev/null; then
    break
  fi
  [ "$i" -eq 30 ] && { echo "SSH injoignable apres 5 minutes" >&2; exit 1; }
  sleep 10
done

echo "==> 4/4 Ansible : configuration et application"
(cd "$ROOT/ansible" && ansible-playbook site.yml "$@")

echo "==> Test de bout en bout"
curl -fsS --retry 10 --retry-delay 3 --retry-connrefused "http://$IP/health"; echo
curl -fsS "http://$IP/info"; echo
echo "OK : http://$IP"
