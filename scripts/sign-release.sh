#!/usr/bin/env bash
# Запасной путь подписи: обычно релиз подписывает скрипт на сервере
# (ssh prod /opt/sinmd-sign/sign-release.sh vX.Y.Z --confirm), ключ живёт только там.
# Этот скрипт нужен, когда сервер недоступен: он подписывает SinMdReader.zip
# из черновика релиза локальным ключом, загружает SinMdReader.zip.sig и публикует релиз.
#
#   scripts/sign-release.sh v0.2.0            — показать, что будет подписано
#   scripts/sign-release.sh v0.2.0 --confirm  — подписать и опубликовать
#
# Ключ: $SINMD_UPDATE_KEY (по умолчанию ~/.sinmdreader-update-key/ed25519.key),
# создаётся один раз: swift scripts/update-key.swift generate <путь>.
# Нужны gh (с правом записи в репозиторий), git, swift, unzip.
#
# Подпись ручается за то, что архив собран из кода, который вы выпускаете. Поэтому перед
# подписью скрипт показывает коммит тега и коммиты с прошлого релиза: подписывайте, только
# если это ваши изменения.
set -euo pipefail
cd "$(dirname "$0")/.."

TAG="${1:?тег релиза, например v0.2.0}"
CONFIRM="${2:-}"
REPO="claudesiniakov/SinMdReader"
KEY="${SINMD_UPDATE_KEY:-$HOME/.sinmdreader-update-key/ed25519.key}"
ARCHIVE="SinMdReader.zip"
APPNAME="SinMdReader.app"

[ -r "$KEY" ] || { echo "Нет ключа $KEY" >&2; exit 1; }
if [[ -n "${SINMD_SIGN_EXPECTED_COMMIT:-}" ]]; then
  source "$(dirname "$0")/release-publish.sh"
  verify_release_commit
fi

# Открытый ключ из исходников должен совпадать с ключом подписи: иначе подпись не примет приложение.
PUB="$(swift scripts/update-key.swift public "$KEY")"
if ! grep -qF "\"$PUB\"" app/Sources/SinMdReader/Updates.swift; then
  echo "Открытый ключ $PUB отсутствует в UpdateSignature.publicKeys" >&2
  exit 1
fi

IS_DRAFT="$(gh release view "$TAG" -R "$REPO" --json isDraft -q .isDraft)"
if [ "$IS_DRAFT" != "true" ] && [[ -z "${SINMD_SIGN_EXPECTED_COMMIT:-}" ]]; then
  echo "Релиз $TAG не черновик: CI публикует черновик, подпись его открывает." >&2
  echo "Перевыпуск: перезапустите job release — он вернёт релиз в черновики с новым архивом." >&2
  exit 1
fi

git fetch -q origin main "refs/tags/$TAG:refs/tags/$TAG"
COMMIT="$(git rev-parse "$TAG^{commit}")"
git merge-base --is-ancestor "$COMMIT" origin/main || { echo "Коммит тега $TAG не в main" >&2; exit 1; }
PREVIOUS="$(gh release view -R "$REPO" --json tagName -q .tagName 2>/dev/null || true)"

WORK="$(mktemp -d)"
trap 'rm -rf "$WORK"' EXIT
gh release download "$TAG" -R "$REPO" -p "$ARCHIVE" -p "$ARCHIVE.sha256" -D "$WORK"
(cd "$WORK" && shasum -a 256 -c "$ARCHIVE.sha256")

# Внутри — только бандл: без абсолютных путей и выходов наверх.
if unzip -Z1 "$WORK/$ARCHIVE" | grep -Ev "^$APPNAME/" | grep -q . \
  || unzip -Z1 "$WORK/$ARCHIVE" | grep -q '\.\./'; then
  echo "В архиве есть файлы вне $APPNAME" >&2
  exit 1
fi
ditto -x -k "$WORK/$ARCHIVE" "$WORK/unpacked"
VERSION="$(/usr/libexec/PlistBuddy -c 'Print :CFBundleShortVersionString' "$WORK/unpacked/$APPNAME/Contents/Info.plist")"
[ "$VERSION" = "${TAG#v}" ] || { echo "В архиве версия $VERSION, а тег $TAG" >&2; exit 1; }
codesign --verify --strict --deep -R='identifier "com.claudesiniakov.sinmdreader"' "$WORK/unpacked/$APPNAME"

echo "Тег:      $TAG → $COMMIT"
echo "Архив:    $(shasum -a 256 "$WORK/$ARCHIVE" | cut -d' ' -f1)  ($(stat -f%z "$WORK/$ARCHIVE") байт, версия $VERSION)"
if [ -n "$PREVIOUS" ] && [ "$PREVIOUS" != "$TAG" ]; then
  echo "Коммиты с $PREVIOUS:"
  git log --format='  %h %an  %s' "$PREVIOUS..$COMMIT"
  echo "Изменённые файлы CI и скриптов:"
  git diff --stat "$PREVIOUS..$COMMIT" -- .github scripts | sed 's/^/  /'
fi

if [ "$CONFIRM" != "--confirm" ]; then
  echo
  echo "Проверьте список. Подписать и опубликовать: $0 $TAG --confirm"
  exit 0
fi

swift scripts/update-key.swift sign "$KEY" "$WORK/$ARCHIVE" > "$WORK/$ARCHIVE.sig"
if [[ -n "${SINMD_SIGN_EXPECTED_COMMIT:-}" ]]; then
  publish_signed_release "$WORK"
else
  gh release upload "$TAG" -R "$REPO" "$WORK/$ARCHIVE.sig" --clobber
  gh release edit "$TAG" -R "$REPO" --draft=false --latest
fi
echo "Опубликован $TAG с офлайн-подписью"
