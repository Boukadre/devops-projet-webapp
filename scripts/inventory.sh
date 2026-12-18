#!/usr/bin/env bash
# Genere ansible/inventory.ini depuis les sorties Terraform (source de verite).
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
KEY="${SSH_KEY:-$HOME/.ssh/id_ed25519_azure_lab}"
LB_PUB="$(terraform -chdir="$ROOT/infra" output -raw public_ip)"
PRIV="$(terraform -chdir="$ROOT/infra" output -json private_ips)"
ip() { python3 -c 'import json,sys; print(json.loads(sys.argv[1])[sys.argv[2]])' "$PRIV" "$1"; }

cat > "$ROOT/ansible/inventory.ini" <<EOF
[lb]
vm-lb ansible_host=$LB_PUB private_ip=$(ip lb)

[app]
vm-app-1 ansible_host=$(ip app-1)
vm-app-2 ansible_host=$(ip app-2)

[db]
vm-db ansible_host=$(ip db)

[ops]
vm-ops ansible_host=$(ip ops)

[all:vars]
ansible_user=azureuser
ansible_ssh_private_key_file=$KEY

[lb:vars]
ansible_ssh_common_args='-o StrictHostKeyChecking=accept-new'

[app:vars]
ansible_ssh_common_args='-o StrictHostKeyChecking=accept-new -o ProxyJump=azureuser@$LB_PUB'

[db:vars]
ansible_ssh_common_args='-o StrictHostKeyChecking=accept-new -o ProxyJump=azureuser@$LB_PUB'

[ops:vars]
ansible_ssh_common_args='-o StrictHostKeyChecking=accept-new -o ProxyJump=azureuser@$LB_PUB'
EOF
