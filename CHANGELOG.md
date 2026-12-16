# Journal des changements

Ce qui change pour ceux qui utilisent claude-docker, du plus récent au plus
ancien. Les changements de comportement, ceux qui demandent une action ou
peuvent surprendre après un `git pull`, sont en tête de chaque entrée.

## 2026-12-16

### Nouveautés

- **Dossiers supplémentaires** : le fichier `mounts` de ce repo (modèle :
  `mounts.template`) liste des dossiers de ta machine à monter dans le
  conteneur, en `/mnt/<nom>` par défaut ou à l'endroit choisi, en lecture
  seule avec `:ro`. Voir « Dossiers supplémentaires » dans le README.
- **`claude-docker --gpu`** (ou `CLAUDE_DOCKER_GPU` dans `.env`) : accès au
  GPU, pour le rendu 3D ou le calcul. NVIDIA (Linux avec NVIDIA Container
  Toolkit, Windows avec Docker Desktop WSL2), ou Intel/AMD avec
  `--gpu=dri` sous Linux. Sans effet sous macOS. Voir « GPU » dans le README.

## 2026-12-04

### Changements de comportement

- **Image** : contient maintenant le client Docker, Compose v2 et Buildx.
  L'image est reconstruite d'elle-même au premier lancement.

### Nouveautés

- **`claude-docker --docker`** (ou `CLAUDE_DOCKER_HOST_DOCKER=1` dans
  `.env`) : monte le socket Docker de l'hôte et lance le conteneur sur le
  réseau de l'hôte, pour que Claude puisse utiliser `docker` et
  `docker compose` sur le projet. Équivaut à un accès root à ta machine :
  lis « Docker de l'hôte » dans le README avant de l'activer.

## 2026-11-27

### Changements de comportement

- **Push** : tout `git push` et tout merge de PR demandent maintenant ton
  accord dans le terminal, par un hook, quel que soit le mode de permission.
  Un push lancé depuis un script ou un outil est refusé, quel que soit le
  chemin par lequel `git` est appelé (`/usr/bin/git`, `sudo git`).
- **Exceptions de push** : un `CLAUDE.md` de repo ne peut plus autoriser un
  push. Utilise `CLAUDE_PUSH_ALLOW=repo:branche` dans `.env`
  (ex. `api:claude/*`).
- **`sudo`** : Claude a `sudo` sans mot de passe dans le conteneur.
  `claude-docker --no-sudo` lance une session sans `sudo` ni privilèges.
- **Clé SSH** : `ssh/` est monté en lecture seule. Si ton `ssh/config` date
  d'avant, supprime-le et relance `setup-ssh-key.sh` (la clé est conservée).
- **Mise à jour de Claude Code** : elle ne se fait plus dans le conteneur, ni
  par `--rebuild`. Les versions de Claude Code et de `mise` sont fixées en
  tête du `dockerfile` ; change-les là pour mettre à jour.
- **Reconstruction** : l'image est reconstruite d'elle-même au premier
  lancement après un changement du `dockerfile`.
- **Repos d'agents** : la synchronisation est faite par un script avant le
  démarrage de Claude, plus par Claude lui-même. `state.tsv` change de format
  (les anciennes dates sont ignorées, une vérification est refaite).

### Ajouts

- `mise` dans l'image : langages et outils installés sans root, conservés
  dans le volume `claude-tools`.
- `.claude-docker/packages` dans un projet : paquets `apt` installés dans une
  image dérivée. `claude-docker --clean` supprime ces images.
- Avertissements au lancement pour les réglages de `.env` mal écrits ;
  `CLAUDE_DOCKER_ENV_FILE` pour utiliser un autre fichier.
- Tests (`tests/`) et CI GitHub Actions.
- `scripts/update-versions.sh` et un workflow hebdomadaire qui ouvre une PR
  quand une nouvelle version de Claude Code ou de `mise` existe.
- Licence MIT.

### Corrections

- Le build échouait sur macOS (GID 20 déjà pris dans Debian).
- `--rebuild` réutilisait le cache et ne réinstallait rien.
- L'entrée par pipe (`echo … | claude-docker -p`) n'était pas transmise.
- Capacités Linux du conteneur réduites, nombre de processus limité.
- Le README décrit ce que le conteneur ne protège pas : projet monté en
  écriture, réseau ouvert, volumes partagés.
