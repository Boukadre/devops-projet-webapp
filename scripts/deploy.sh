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
LB="$(terraform -chdir="$ROOT/infra" output -raw public_ip)"

echo "==> 2/4 Oubli des anciennes cles d'hote (IP privees reutilisees)"
PRIVATE_IPS="$(terraform -chdir="$ROOT/infra" output -json private_ips | python3 -c 'import json,sys; print(" ".join(json.load(sys.stdin).values()))')"
for h in $LB $PRIVATE_IPS; do ssh-keygen -R "$h" >/dev/null 2>&1 || true; done

echo "==> 3/4 Attente du load balancer (SSH)"
for i in $(seq 1 30); do
  if ssh -i "$KEY" -o BatchMode=yes -o ConnectTimeout=5 -o StrictHostKeyChecking=accept-new "azureuser@$LB" true 2>/dev/null; then
    break
  fi
  [ "$i" -eq 30 ] && { echo "SSH injoignable apres 5 minutes" >&2; exit 1; }
  sleep 10
done

echo "==> 4/4 Ansible : inventaire, configuration, application"
"$ROOT/scripts/inventory.sh"
(cd "$ROOT/ansible" && ansible-playbook site.yml "$@")

echo "==> Test de bout en bout"
curl -fsS --retry 10 --retry-delay 3 --retry-connrefused "http://$LB/health"; echo
curl -fsS "http://$LB/info"; echo
BACKENDS="$(for i in 1 2 3 4; do curl -fsS -D - -o /dev/null "http://$LB/health" | grep -i '^x-served-by' | tr -d '\r'; done | sort -u | wc -l | tr -d ' ')"
[ "$BACKENDS" -eq 2 ] || { echo "Le load balancer n'utilise pas les 2 serveurs ($BACKENDS)" >&2; exit 1; }
echo "OK : http://$LB (2 serveurs applicatifs actifs)"
