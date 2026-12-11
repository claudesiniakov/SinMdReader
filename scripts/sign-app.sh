#!/usr/bin/env bash
# Подписывает бандл: постоянным сертификатом, если задан SIGN_IDENTITY, иначе ad hoc.
# Ad hoc подписи достаточно для запуска, но Gatekeeper всё равно спросит разрешение.
set -euo pipefail
APP="${1:?нужен путь к .app}"
IDENTITY="${SIGN_IDENTITY:--}"

if [ "${REQUIRE_IDENTITY:-0}" = "1" ] && [ "$IDENTITY" = "-" ]; then
  echo "Нужен сертификат подписи: SIGN_IDENTITY не задан" >&2
  exit 1
fi

# codesign отвергает FinderInfo и прочие атрибуты Finder на файлах бандла.
xattr -cr "$APP"
codesign --force --deep --sign "$IDENTITY" "$APP"
codesign --verify --strict --deep "$APP"
echo "Подписано: $APP ($([ "$IDENTITY" = "-" ] && echo "ad hoc" || echo "сертификат"))"
