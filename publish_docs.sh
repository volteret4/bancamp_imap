#!/usr/bin/env bash
# Publica docs/ (generado por bc_static_generator.py) a GitHub Pages: commit +
# push a main si hay cambios. Requiere GH_PAT (token fine-grained,
# contents:write sobre este repo) en el .env — configurable desde el panel ⚙.
#
# Seguridad: antes de publicar comprueba que el HEAD local (aparte del commit
# de docs/ que vamos a crear) coincide EXACTAMENTE con el main real de GitHub.
# Si hay historial local sin subir (desarrollo normal en el repo origen que
# aún no se ha pusheado a mano), se aborta en vez de publicarlo de golpe.
# Si es al revés (en GitHub hay commits que aquí faltan, p. ej. un PR recién
# mergeado), se avanza main con un fast-forward y se publica encima.
set -euo pipefail
cd "$(dirname "$0")"

# En Docker, .git es un puntero de submodule ("gitdir: ../../.git/modules/...")
# que resuelve a una ruta del HOST inaccesible dentro del contenedor. Si el
# compose monta el gitdir real en /gitdir, usarlo explícito evita depender de
# esa resolución relativa rota.
if [ -d /gitdir ]; then
    export GIT_DIR=/gitdir
    export GIT_WORK_TREE="$(pwd)"
fi

if [ -f .env ]; then
    set -a
    source .env
    set +a
elif [ -f .encrypted.env ] && command -v sops >/dev/null; then
    # sin .env en claro: el cifrado con sops
    set -a
    eval "$(sops -d .encrypted.env)"
    set +a
fi

if [ -z "${GH_PAT:-}" ]; then
    echo "GH_PAT no configurado (panel ⚙ o .env) — no se publica nada."
    exit 0
fi

# Repo de GitHub donde se publica docs/ (usuario/repo); por defecto, el original
REMOTE_URL="https://x-access-token:${GH_PAT}@github.com/${PUBLISH_REPO:-volteret4/bancamp_imap}.git"

if ! git fetch --quiet "$REMOTE_URL" main; then
    echo "❌ No se pudo contactar GitHub (revisa GH_PAT / conectividad)."
    exit 1
fi

REMOTE_HEAD="$(git rev-parse FETCH_HEAD)"
LOCAL_HEAD="$(git rev-parse HEAD)"

# Commits de docs/ de ejecuciones anteriores cuyo push falló (p. ej. GH_PAT
# caducado). No son "desarrollo sin publicar": se suben en esta ejecución.
# Sin esto, un solo push fallido bloqueaba todas las ejecuciones siguientes
# (HEAD local ≠ main) aunque se renovara el token.
solo_docs_del_bot() {
    git merge-base --is-ancestor "$REMOTE_HEAD" HEAD &&
    [ -z "$(git log --format=%an "$REMOTE_HEAD"..HEAD | grep -vx tumtumpa-bot)" ] &&
    git diff --quiet "$REMOTE_HEAD" HEAD -- . ':(exclude)docs'
}

# Local simplemente por detrás de GitHub (PR mergeado allí sin hacer pull aquí).
# --ff-only no crea merges ni pisa cambios locales: si los commits nuevos tocan
# un archivo modificado aquí, git se niega y no se cambia nada.
if [ "$REMOTE_HEAD" != "$LOCAL_HEAD" ] &&
    [ "$(git symbolic-ref --quiet --short HEAD)" = main ] &&
    git merge-base --is-ancestor HEAD "$REMOTE_HEAD"; then
    if ! git merge --quiet --ff-only "$REMOTE_HEAD"; then
        echo "❌ En GitHub hay commits nuevos y no se pueden traer: chocan con"
        echo "   cambios locales sin commitear (detalle arriba). Resuélvelo a mano"
        echo "   en el repo del host. No se publica nada en esta ejecución."
        exit 1
    fi
    # Sin los títulos de los commits: ofelia-avisos busca «error» en la salida.
    echo "main local avanzado a GitHub: ${LOCAL_HEAD:0:7} → ${REMOTE_HEAD:0:7}" \
         "(si cambia server.py, reinicia el contenedor)."
    LOCAL_HEAD="$REMOTE_HEAD"
fi

if [ "$REMOTE_HEAD" != "$LOCAL_HEAD" ] && solo_docs_del_bot; then
    echo "Hay commits de docs/ de ejecuciones anteriores sin subir; se suben ahora."
elif [ "$REMOTE_HEAD" != "$LOCAL_HEAD" ]; then
    echo "⚠ El HEAD local no coincide con main en GitHub — hay commits locales sin"
    echo "  publicar de antes (desarrollo normal del repo) que no queremos"
    echo "  subir de golpe junto con docs/. Publícalos a mano primero:"
    echo "  git push origin main   (en el repo del host; si han divergido, antes"
    echo "  git pull --rebase)"
    echo "  No se toca docs/ ni se publica nada en esta ejecución."
    exit 1
fi

git add docs
if git diff --cached --quiet; then
    if [ "$REMOTE_HEAD" = "$LOCAL_HEAD" ]; then
        echo "docs/ sin cambios, nada que publicar."
        exit 0
    fi
else
    git -c user.email="tumtumpa-bot@localhost" -c user.name="tumtumpa-bot" \
        commit -m "auto: actualiza docs $(date -u +%F)"
fi

if ! git push "$REMOTE_URL" HEAD:main; then
    # Deshace los commits del bot (los cambios de docs/ quedan en el árbol)
    # para que la próxima ejecución parta otra vez de main y no se atasque.
    git reset --soft "$REMOTE_HEAD"
    echo "❌ Falló el push (¿GH_PAT caducado o sin contents:write?). docs/ queda"
    echo "   pendiente; se reintentará en la próxima ejecución."
    exit 1
fi

echo "docs/ publicado en GitHub Pages."
