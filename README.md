# Projet DevOps 1 : application web sur Azure

> **Présentation du projet :** [docs/presentation.pdf](docs/presentation.pdf)

API web **FastAPI + PostgreSQL** déployée sur Azure avec **Terraform** et **Ansible**, derrière un **load balancer**, en **une seule commande**. Les 5 niveaux du sujet (0 à 4) sont réalisés, CI/CD comprise.

## Architecture

```mermaid
flowchart LR
  I[Internet] -->|80| LB[vm-lb : nginx]
  ADM[Admin] -->|22, IP admin seule| LB
  LB --> A1[vm-app-1 : nginx + uvicorn]
  LB --> A2[vm-app-2 : nginx + uvicorn]
  A1 -->|5432| DB[(vm-db : PostgreSQL 16)]
  A2 -->|5432| DB
```

| VM | Rôle | Exposition |
|---|---|---|
| `vm-lb` | Load balancer nginx (round robin) | Seule IP publique : 80 ouvert, 22 depuis l'IP de l'admin |
| `vm-app-1`, `vm-app-2` | nginx + API uvicorn (service systemd) | Aucune IP publique, port 80 depuis le LB seulement |
| `vm-db` | PostgreSQL 16 | Aucune IP publique, port 5432 depuis les 2 VM app seulement |

Région `francecentral`, 5 VM `Standard_B1s` sous Ubuntu 24.04 : 4 pour le service web, 1 pour le runner CD `vm-ops`.

## Niveaux du sujet

| Niveau | Exigence | Réalisation |
|---|---|---|
| 0 | VM avec application et base, accessible depuis Internet | API accessible sur le port 80. **La base n'est jamais exposée** (voir Sécurité) |
| 1 | Mises à jour automatisées avec Ansible | `ansible/site.yml`, idempotent. Mise à jour d'une VM à la fois (`serial: 1`) |
| 2 | Terraform + Ansible, déploiement en une commande | `./scripts/deploy.sh` (environ 7 min depuis un compte vide) |
| 3 | 1 LB, 2 VM applicatives, une base commune | Architecture ci-dessus, 16 objets gérés par Terraform |
| 4 | Pipeline CI/CD | **CI** : GitHub Actions, 5 jobs. **CD** : runner auto-hébergé `vm-ops`, déploiement automatique après chaque CI verte sur `main` |

## Démarrage

Prérequis : `az` (connecté), `terraform`, `ansible`, une clé SSH `~/.ssh/id_ed25519_azure_lab` chargée dans l'agent.

```bash
az login
export ARM_SUBSCRIPTION_ID="$(az account show --query id -o tsv)"
ssh-add ~/.ssh/id_ed25519_azure_lab
./scripts/deploy.sh                          # infra + configuration + test de bout en bout
./scripts/deploy.sh -e app_version=1.1.0     # mise à jour de la version, sans coupure
./scripts/destroy.sh                         # détruit toute l'infrastructure
```

`deploy.sh` enchaîne : `terraform apply`, génération de l'inventaire depuis les sorties Terraform, attente du LB, `ansible-playbook`, puis un test qui vérifie que **les deux** serveurs applicatifs répondent.

Tests locaux de l'API : `pip install -r requirements-dev.txt && pytest -q`.

## Structure du dépôt

| Chemin | Contenu |
|---|---|
| `app/` | API FastAPI (`/health`, `/info`, `/items`) |
| `tests/` | Tests unitaires (base simulée) |
| `db/migrations/` | Migrations SQL versionnées |
| `infra/` | Terraform : réseau, pare-feu, 5 VM |
| `ansible/` | Playbook `site.yml` et variables |
| `scripts/` | `deploy.sh`, `destroy.sh`, `inventory.sh` |
| `.github/workflows/ci.yml` | Pipeline CI |

## Sécurité

- **Base non exposée** : pas d'IP publique, pare-feu Azure + `pg_hba.conf` limités aux IP des 2 serveurs app, authentification `scram-sha-256`.
- **Segmentation réseau** : chaque flux est une règle explicite. Une règle `Deny` (priorité 4000) bloque le reste du trafic interne, car Azure autorise par défaut les VM d'un même réseau à communiquer.
- **SSH** : clé uniquement, mot de passe désactivé, 22 ouvert à la seule IP de l'admin, rebond par le LB pour les autres VM.
- **Secrets** : mot de passe de la base généré (32 caractères), stocké hors Git (`.secrets/`), injecté dans un fichier `0640 root:webapp`, jamais affiché (`no_log`). Aucune valeur sensible dans le dépôt, vérifié sur tout l'historique.
- **Service applicatif** : utilisateur système sans shell, code en lecture seule (propriété de root), durcissement systemd (`NoNewPrivileges`, `ProtectSystem=strict`, `PrivateTmp`).
- **Application** : requêtes SQL paramétrées, entrées validées, erreurs de base sans fuite de détail.

## CI (GitHub Actions)

| Job | Contrôle |
|---|---|
| Tests Python | `pytest` |
| Terraform | `fmt -check`, `init -backend=false`, `validate` |
| Ansible | `ansible-playbook --syntax-check` |
| Scripts shell | `shellcheck` |
| Sécurité | `pip-audit` (dépendances) et `gitleaks` (secrets, historique complet) |

Permissions du jeton limitées à la lecture. Les dépendances Python directes sont épinglées.

## Validations réalisées

| Test | Résultat |
|---|---|
| Déploiement depuis un compte vide | 16 objets Terraform, environ 7 min, sans intervention |
| Second `deploy.sh` sur l'infra existante | Terraform sans changement, Ansible `changed=0` (idempotent) |
| Répartition de charge | L'en-tête `X-Served-By` alterne entre `vm-app-1` et `vm-app-2` |
| Panne d'un serveur applicatif | 8 requêtes sur 8 en `200`, le LB rejoue sur l'autre serveur |
| Mise à jour pendant 45 requêtes continues | 45 réponses `200`, aucune erreur |
| Base depuis Internet / depuis le LB / depuis une VM app | Bloquée / bloquée / autorisée |

## Déploiement continu (niveau 4)

`git push` sur `main` → CI (5 jobs) → si elle est verte, workflow **CD** sur un runner GitHub auto-hébergé `vm-ops` (10.10.1.40, sans IP publique) → `ansible-playbook site.yml` (une VM applicative à la fois) → test de bout en bout (`/info` et 2 serveurs actifs).

**Pourquoi un runner auto-hébergé :** le compte Azure ne permet pas d'attribuer des rôles (pas d'OIDC GitHub → Azure) et le SSH n'est ouvert qu'à l'IP admin. Le runner contacte GitHub en sortie : aucun port entrant n'est ouvert.

**Sécurité**
- Déclenché uniquement par `workflow_run` après une CI réussie sur un push de `main` du dépôt, jamais par une PR ou un fork. Les workflows de forks exigent une approbation.
- Aucun secret dans GitHub : le mot de passe de la base et la clé SSH restent sur `vm-ops` (0600).
- Clé de déploiement dédiée, acceptée uniquement depuis 10.10.1.40 (`from=` dans `authorized_keys`).
- Utilisateur `runner` sans sudo. Règles NSG limitées : 150 (SSH ops → VM) et 160 (HTTP ops → lb).

**Installation du runner** : `ansible-playbook ansible/runner.yml -e runner_version=… -e runner_sha256=… -e runner_token=…` (token à usage unique, saisi masqué, archive vérifiée par SHA-256).

**Preuve** : passage de 1.0.0 à 1.1.0 par un simple `git push`. Run CD de 55 s. Sonde à 1 requête/s depuis Internet : **193 requêtes, 0 échec**.

## Preuves (captures Azure et tests)

![Topologie Azure](docs/captures/fig1-topologie.png)
![Ressources du groupe](docs/captures/fig2-groupe-ressources.png)
![IP publiques](docs/captures/fig3-ip-publiques.png)
![vm-db sans IP publique](docs/captures/fig4-vm-db-reseau.png)
![Regles NSG](docs/captures/fig5-nsg-regles.png)
![Tests load balancing et isolation](docs/captures/fig6-tests-terminal.png)

## Limites connues

- **Un seul runner CD** (`vm-ops`) : s'il tombe, le déploiement reste possible à la main avec `deploy.sh`. Piste : environnement GitHub « production » avec approbation, et runner éphémère.
- **HTTP uniquement** : pas de HTTPS (il faudrait un nom de domaine et un certificat).
- **Base unique** : un seul serveur PostgreSQL, sans réplication ni sauvegarde automatique.
- **Health check passif** : nginx open source écarte un serveur après des erreurs, sans sonde active.
- **État Terraform local** : pas de backend distant.
- **Copie du code** : le module `copy` d'Ansible ne supprime pas les fichiers retirés de la source.
