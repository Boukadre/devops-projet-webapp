#!/usr/bin/env bash
# Demonstration des preuves sur l'infra deployee (lecture seule, ne modifie rien).
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
KEY="${SSH_KEY:-$HOME/.ssh/id_ed25519_azure_lab}"
SSH=(ssh -i "$KEY" -o StrictHostKeyChecking=accept-new -o ConnectTimeout=5 -o LogLevel=ERROR)

IP="$(terraform -chdir="$ROOT/infra" output -raw public_ip)"
PRIV="$(terraform -chdir="$ROOT/infra" output -json private_ips)"
ip() { python3 -c 'import json,sys; print(json.loads(sys.argv[1])[sys.argv[2]])' "$PRIV" "$1"; }
DB="$(ip db)"; APP1="$(ip app-1)"

titre() { printf '\n\033[1;34m== %s\033[0m\n' "$1"; }
ok()    { printf '\033[32m[OK]\033[0m %s\n' "$1"; }
ko()    { printf '\033[31m[KO]\033[0m %s\n' "$1"; ECHEC=1; }
ECHEC=0

titre "1. L'application repond via le load balancer ($IP)"
INFO="$(curl -fsS "http://$IP/info")" && ok "GET /info -> $INFO" || ko "GET /info"

titre "2. Repartition de charge (6 requetes)"
SERVEURS="$(for _ in 1 2 3 4 5 6; do
  curl -fsS -D - -o /dev/null "http://$IP/health" | grep -i '^x-served-by' | tr -d '\r'
done | tee /dev/stderr | sort -u | wc -l | tr -d ' ')"
[ "$SERVEURS" -eq 2 ] && ok "2 serveurs applicatifs differents" || ko "$SERVEURS serveur(s) seulement"

titre "3. Isolation de la base PostgreSQL ($DB:5432)"
if nc -z -w 3 "$IP" 5432 2>/dev/null; then ko "Internet -> base : ouvert"; else ok "Internet -> base : refuse"; fi
if "${SSH[@]}" "azureuser@$IP" "nc -z -w 3 $DB 5432" 2>/dev/null; then
  ko "vm-lb -> base : ouvert"; else ok "vm-lb -> base : refuse (regle 4000)"; fi
if "${SSH[@]}" -J "azureuser@$IP" "azureuser@$APP1" "nc -z -w 3 $DB 5432" 2>/dev/null; then
  ok "vm-app-1 -> base : autorise (regle 140)"; else ko "vm-app-1 -> base : refuse"; fi

titre "4. Version deployee par la CD"
VERSION="$(python3 -c 'import json,sys; print(json.loads(sys.argv[1])["version"])' "$INFO")"
ok "Version en production : $VERSION (derniers deploiements : onglet Actions > CD)"

titre "Bilan"
if [ "$ECHEC" -eq 0 ]; then ok "Toutes les preuves sont valides"; else ko "Au moins une preuve a echoue"; exit 1; fi
