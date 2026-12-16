#!/usr/bin/env bash
# Tests du lanceur sans Docker : un faux binaire docker affiche les arguments
# de `docker run` au lieu de lancer le conteneur.
# Usage : tests/launcher.test.sh       (bash, outils de base ; Linux ou macOS)
set -u

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
TMP="$(cd "$(mktemp -d)" && pwd -P)"
trap 'rm -rf "$TMP"' EXIT

mkdir -p "$TMP/bin" "$TMP/proj" "$TMP/m/Modeles" "$TMP/m/tex" "$TMP/m/avec espace" "$TMP/autre/tex"
# Faux docker : `run … start.sh` affiche ses arguments un par ligne ; le test
# du GPU (`run --gpus`) réussit si FAKE_GPU=1 ; le reste (build, inspect) réussit.
cat > "$TMP/bin/docker" <<'EOF'
#!/usr/bin/env bash
case "$*" in
    *start.sh*) printf '%s\n' "$@" ;;
    *--gpus*) [ "${FAKE_GPU:-}" = 1 ] ;;
esac
EOF
chmod +x "$TMP/bin/docker"
echo "CLAUDE_CODE_OAUTH_TOKEN=x" > "$TMP/env"

fail=0
n=0
launch() { # <arguments…> : sortie (stdout et stderr) du lanceur
    (cd "$TMP/proj" && PATH="$TMP/bin:$PATH" CLAUDE_DOCKER_ENV_FILE="$TMP/env" \
        CLAUDE_DOCKER_MOUNTS_FILE="$TMP/mounts" bash "$ROOT/bin/claude-docker" "$@" 2>&1)
}
check() { # <description> <attendu|!absent> <arguments du lanceur…>
    local what=$1 want=$2 out
    shift 2
    n=$((n + 1))
    out="$(launch "$@")"
    if [[ "$want" == '!'* ]]; then
        ! printf '%s\n' "$out" | grep -qF -- "${want#!}" && return
    else
        printf '%s\n' "$out" | grep -qF -- "$want" && return
    fi
    fail=$((fail + 1))
    echo "ÉCHEC  $what"
    printf '%s\n' "$out" | tail -n 20 | sed 's/^/    /'
}

# --- Dossiers supplémentaires
check "sans fichier mounts : liste vide" "CLAUDE_DOCKER_MOUNTS=" --version
cat > "$TMP/mounts" <<EOF
# commentaire
$TMP/m/Modeles
  $TMP/m/tex:ro   # textures
$TMP/m/avec espace:/data/x/:rw
$TMP/m/absent
$TMP/autre/tex
$TMP/autre/tex:/mnt/tex2
/:relatif
EOF
printf '%s\r\n' "$TMP/m/Modeles:/crlf" >> "$TMP/mounts"
check "destination par défaut /mnt/<nom>" "$TMP/m/Modeles:/mnt/Modeles" --version
check "lecture seule, espaces et commentaire retirés" "$TMP/m/tex:/mnt/tex:ro" --version
check "destination choisie, chemin avec espace, :rw" "$TMP/m/avec espace:/data/x" --version
check "fin de ligne Windows retirée" "$TMP/m/Modeles:/crlf" --version
check "source introuvable signalée" "$TMP/m/absent introuvable" --version
check "destination en double signalée" "/mnt/tex déjà utilisé" --version
check "même nom avec une autre destination accepté" "$TMP/autre/tex:/mnt/tex2" --version
check "destination relative refusée" "destination invalide 'relatif'" --version
check "liste transmise à Claude" "CLAUDE_DOCKER_MOUNTS=/mnt/Modeles,/mnt/tex:ro,/data/x,/mnt/tex2,/crlf" --version
check "arguments de claude transmis" "--version" --version

# --- GPU
check "sans --gpu : pas de GPU" "!--gpus" --version
if [[ "$(uname -s)" == Darwin ]]; then
    check "--gpu sous macOS signalé" "n'a pas accès au GPU" --gpu --version
else
    check "--gpu : GPU NVIDIA indisponible signalé" "GPU NVIDIA inaccessible" --gpu --version
    check "--gpu : lancement sans GPU si indisponible" "!--gpus" --gpu --version
    FAKE_GPU=1 check "--gpu : tous les GPU NVIDIA" "NVIDIA_DRIVER_CAPABILITIES=all" --gpu --version
    FAKE_GPU=1 check "--gpu : Claude le sait" "CLAUDE_DOCKER_GPU=nvidia" --gpu --version
    FAKE_GPU=1 check "--gpu=0,1 : GPU choisis" '"device=0,1"' --gpu=0,1 --version
    FAKE_GPU=1 CLAUDE_DOCKER_GPU=all check "CLAUDE_DOCKER_GPU de l'environnement" "CLAUDE_DOCKER_GPU=nvidia" --version
    echo "CLAUDE_DOCKER_GPU=1" >> "$TMP/env"
    FAKE_GPU=1 check "CLAUDE_DOCKER_GPU de .env" "CLAUDE_DOCKER_GPU=nvidia" --version
    echo "CLAUDE_CODE_OAUTH_TOKEN=x" > "$TMP/env"
    if [[ ! -d /dev/dri ]]; then
        check "--gpu=dri sans /dev/dri signalé" "/dev/dri absent" --gpu=dri --version
    fi
fi
check "valeur de GPU inconnue signalée" "valeur inconnue 'truc'" --gpu=truc --version
check "valeur de .env écrasée quand pas de GPU" "CLAUDE_DOCKER_GPU=" --gpu=truc --version

if [ "$fail" -gt 0 ]; then
    echo "lanceur : $fail échec(s) sur $n"
    exit 1
fi
echo "lanceur : $n vérifications OK"
