#!/usr/bin/env bash
# ============================================================
#  ERP Gastronómico — Paquete para AWS Elastic Beanstalk
#  Genera un .zip con la API (Express + Prisma) y el build de React
#  servidos por la misma app Node.js bajo una sola URL.
#
#  Uso (Git Bash, WSL, Linux, macOS o AWS CloudShell), desde la raíz del repo:
#     bash deploy/elastic-beanstalk/empaquetar.sh
#  Opcional (tiempo real): exporta antes VITE_SUPABASE_URL y VITE_SUPABASE_PUBLISHABLE_KEY.
#
#  Solo se empaquetan archivos versionados o no ignorados por .gitignore:
#  nunca entran backend/.env ni prisma/datos/restaurante.json.
# ============================================================
set -euo pipefail
RAIZ=$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)
SALIDA="$RAIZ/deploy/elastic-beanstalk"
TMP=$(mktemp -d)
trap 'rm -rf "$TMP"' EXIT
cd "$RAIZ"

echo "1/4  Copiando fuentes versionadas..."
git ls-files --cached --others --exclude-standard -- backend frontend \
  | while read -r f; do [ -f "$f" ] && echo "$f"; done \
  | tar -cf - -T - | tar -xf - -C "$TMP"

echo "2/4  Compilando el frontend (VITE_API_URL=/api, misma URL que la API)..."
( cd "$TMP/frontend" && npm ci --no-audit --no-fund && VITE_API_URL=/api npm run build )

echo "3/4  Armando el paquete..."
PKG="$TMP/paquete"
mkdir -p "$PKG"
cp -r "$TMP/backend/src" "$TMP/backend/prisma" "$TMP/backend/package.json" \
      "$TMP/backend/package-lock.json" "$TMP/backend/Procfile" "$PKG/"
cp -r "$TMP/frontend/dist" "$PKG/public"

VERSION="erp-gastronomico-eb-$(date +%Y%m%d-%H%M)"
echo "4/4  Comprimiendo $VERSION.zip ..."
( cd "$PKG" && zip -qr "$TMP/$VERSION.zip" . )
cp "$TMP/$VERSION.zip" "$SALIDA/"
echo
echo "Listo: deploy/elastic-beanstalk/$VERSION.zip"
echo "Súbelo en Elastic Beanstalk → Crear entorno → Código de la aplicación → Cargar el código."
