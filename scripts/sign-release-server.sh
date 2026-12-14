#!/usr/bin/env bash
# Подпись релизов SinMdReader офлайн-ключом Ed25519. Ключ живёт только на этом сервере
# (/opt/sinmd-sign/ed25519.pem), на GitHub его нет: взлом аккаунта или токена CI не даёт
# выпустить обновление, которое примет приложение.
#
#   sign-release.sh v0.5.1            — показать, что будет подписано
#   sign-release.sh v0.5.1 --confirm  — подписать и опубликовать
#
# Порядок: CI по тегу собирает черновик релиза, этот скрипт подписывает архив,
# загружает SinMdReader.zip.sig и открывает релиз. Подпись ручается за то, что архив
# собран из кода, который вы выпускаете: перед подписью смотрите список коммитов.
set -euo pipefail

TAG="${1:?тег релиза, например v0.5.1}"
CONFIRM="${2:-}"
REPO="claudesiniakov/SinMdReader"
KEY="/opt/sinmd-sign/ed25519.pem"
ARCHIVE="SinMdReader.zip"
APPNAME="SinMdReader.app"

[ -r "$KEY" ] || { echo "Нет ключа $KEY" >&2; exit 1; }
if [[ -n "${SINMD_SIGN_EXPECTED_COMMIT:-}" ]]; then
  source "$(dirname "$0")/release-publish.sh"
  verify_release_commit
fi

IS_DRAFT="$(gh release view "$TAG" -R "$REPO" --json isDraft -q .isDraft)"
if [ "$IS_DRAFT" != "true" ] && [[ -z "${SINMD_SIGN_EXPECTED_COMMIT:-}" ]]; then
  echo "Релиз $TAG не черновик: CI собирает черновик, подпись его открывает." >&2
  exit 1
fi

# Открытый ключ из кода тега должен совпадать с ключом подписи: иначе подпись не примет приложение.
PUB="$(openssl pkey -in "$KEY" -pubout -outform DER | tail -c 32 | base64)"
UPDATES="$(mktemp)"
WORK=""; trap '[ -n "$WORK" ] && rm -rf "$WORK"; rm -f "$UPDATES"' EXIT
gh api "repos/$REPO/contents/app/Sources/SinMdReader/Updates.swift?ref=$TAG" -q .content | base64 -d > "$UPDATES"
grep -qF "\"$PUB\"" "$UPDATES" || { echo "Открытый ключ $PUB отсутствует в UpdateSignature.publicKeys тега $TAG" >&2; exit 1; }

# Тег аннотированный (из его сообщения CI взял заметки) и его коммит входит в main.
[ "$(gh api "repos/$REPO/git/refs/tags/$TAG" -q .object.type)" = "tag" ] || { echo "Тег $TAG не аннотированный" >&2; exit 1; }
STATUS="$(gh api "repos/$REPO/compare/main...$TAG" -q .status)"
{ [ "$STATUS" = "behind" ] || [ "$STATUS" = "identical" ]; } || { echo "Коммит тега $TAG не в main (статус $STATUS)" >&2; exit 1; }

WORK="$(mktemp -d)"
gh release download "$TAG" -R "$REPO" -p "$ARCHIVE" -p "$ARCHIVE.sha256" -D "$WORK"
(cd "$WORK" && sha256sum -c "$ARCHIVE.sha256")

# Внутри — только бандл: без абсолютных путей и выходов наверх.
if unzip -Z1 "$WORK/$ARCHIVE" | grep -Ev "^$APPNAME/" | grep -q . \
  || unzip -Z1 "$WORK/$ARCHIVE" | grep -q '\.\./'; then
  echo "В архиве есть файлы вне $APPNAME" >&2
  exit 1
fi
unzip -p "$WORK/$ARCHIVE" "$APPNAME/Contents/Info.plist" > "$WORK/Info.plist"
VERSION="$(python3 -c 'import plistlib,sys; print(plistlib.load(open(sys.argv[1],"rb"))["CFBundleShortVersionString"])' "$WORK/Info.plist")"
[ "$VERSION" = "${TAG#v}" ] || { echo "В архиве версия $VERSION, а тег $TAG" >&2; exit 1; }

echo "Тег:      $TAG (коммит $(gh api "repos/$REPO/git/refs/tags/$TAG" -q .object.sha | cut -c1-7))"
echo "Архив:    $(sha256sum "$WORK/$ARCHIVE" | cut -d' ' -f1)  ($(stat -c %s "$WORK/$ARCHIVE") байт, версия $VERSION)"
PREVIOUS="$(gh release view -R "$REPO" --json tagName -q .tagName 2>/dev/null || true)"
if [ -n "$PREVIOUS" ] && [ "$PREVIOUS" != "$TAG" ]; then
  echo "Коммиты с $PREVIOUS:"
  gh api "repos/$REPO/compare/$PREVIOUS...$TAG" -q '.commits[] | "  " + .sha[0:7] + "  " + (.commit.message | split("\n")[0])'
fi

if [ "$CONFIRM" != "--confirm" ]; then
  echo
  echo "Проверьте список. Подписать и опубликовать: $0 $TAG --confirm"
  exit 0
fi

openssl pkeyutl -sign -rawin -inkey "$KEY" -in "$WORK/$ARCHIVE" -out "$WORK/raw.sig"
openssl pkey -in "$KEY" -pubout -out "$WORK/pub.pem"
openssl pkeyutl -verify -rawin -pubin -inkey "$WORK/pub.pem" -in "$WORK/$ARCHIVE" -sigfile "$WORK/raw.sig" > /dev/null
base64 -w0 "$WORK/raw.sig" > "$WORK/$ARCHIVE.sig"
echo >> "$WORK/$ARCHIVE.sig"

if [[ -n "${SINMD_SIGN_EXPECTED_COMMIT:-}" ]]; then
  publish_signed_release "$WORK"
else
  gh release upload "$TAG" -R "$REPO" "$WORK/$ARCHIVE.sig" --clobber
  gh release edit "$TAG" -R "$REPO" --draft=false --latest
fi
echo "Опубликован $TAG с офлайн-подписью"
