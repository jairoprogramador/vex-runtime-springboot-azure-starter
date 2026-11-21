#!/bin/sh
# Imprime el tag vX.Y.Z que corresponde a HEAD según los commits (Conventional Commits) hechos
# desde el último tag vX.Y.Z alcanzable; no imprime nada si no hay commits nuevos.
#   BREAKING CHANGE o «tipo!:»  -> mayor
#   feat                        -> menor
#   cualquier otro              -> parche
# uso: sh scripts/siguiente-version.sh   (dentro del repositorio, con todo el historial y los tags)
set -eu

ultimo="$(git tag --merged HEAD --list 'v[0-9]*' --sort=-v:refname |
  grep -E '^v[0-9]+\.[0-9]+\.[0-9]+$' | head -n 1 || true)"

if [ -n "$ultimo" ]; then
  rango="$ultimo..HEAD"
else
  ultimo="v0.0.0"
  rango="HEAD"
fi

[ "$(git rev-list --count "$rango")" -gt 0 ] || exit 0

version="${ultimo#v}"
mayor="${version%%.*}"
resto="${version#*.}"
menor="${resto%%.*}"
parche="${resto#*.}"

if git log --format='%B' "$rango" | grep -Eq '(^BREAKING[ -]CHANGE:)|(^[a-z]+(\([^)]*\))?!:)'; then
  mayor=$((mayor + 1)) menor=0 parche=0
elif git log --format='%s' "$rango" | grep -Eq '^feat(\([^)]*\))?:'; then
  menor=$((menor + 1)) parche=0
else
  parche=$((parche + 1))
fi

printf 'v%s.%s.%s\n' "$mayor" "$menor" "$parche"
