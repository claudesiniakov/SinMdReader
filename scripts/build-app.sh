#!/usr/bin/env bash
# Собирает SinMdReader.app (arm64) и упаковывает в build/SinMdReader.zip:
# страница редактора, рендер диаграмм, Swift-бинарь, иконка, Info.plist, подпись.
set -euo pipefail
cd "$(dirname "$0")/.."

# Версия — из имени тега, если собираем релиз (перевыпуск на том же коммите возможен),
# иначе из последнего тега vX.Y.Z. Номер сборки — число коммитов.
if [ -n "${GITHUB_REF_NAME:-}" ] && [ "${GITHUB_REF:-}" = "refs/tags/${GITHUB_REF_NAME}" ]; then
  VERSION="${VERSION:-${GITHUB_REF_NAME#v}}"
else
  VERSION="${VERSION:-$( (git describe --tags --abbrev=0 --match 'v*' 2>/dev/null || true) | sed 's/^v//')}"
fi
VERSION="${VERSION:-0.0.0}"
BUILD_NUMBER="$(git rev-list --count HEAD 2>/dev/null || echo 1)"
APP="build/SinMdReader.app"

echo "— зависимости страницы редактора"
if [ ! -d node_modules ]; then
  npm ci
fi

echo "— страница редактора"
npx vite build --config vite.editor.config.js

echo "— рендер диаграмм (@dskripchenko/diagrams, MIT)"
mkdir -p app/Resources
cp node_modules/@dskripchenko/diagrams/dist/index.cjs app/Resources/diagrams.cjs
cp node_modules/@dskripchenko/diagrams/LICENSE app/Resources/diagrams-LICENSE.txt

echo "— приложение"
swift build --package-path app -c release --arch arm64
BIN="$(swift build --package-path app -c release --arch arm64 --show-bin-path)/SinMdReader"

rm -rf build
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
cp "$BIN" "$APP/Contents/MacOS/SinMdReader"
cp -R app/Resources/. "$APP/Contents/Resources/"

# Иконка: Resources/AppIcon.png (1024×1024, рисует scripts/make-icon.swift) → AppIcon.icns
ICONSET="build/AppIcon.iconset"
mkdir -p "$ICONSET"
for size in 16 32 128 256 512; do
  sips -z $size $size Resources/AppIcon.png --out "$ICONSET/icon_${size}x${size}.png" >/dev/null
  sips -z $((size * 2)) $((size * 2)) Resources/AppIcon.png --out "$ICONSET/icon_${size}x${size}@2x.png" >/dev/null
done
iconutil -c icns "$ICONSET" -o "$APP/Contents/Resources/AppIcon.icns"
rm -rf "$ICONSET"

cat > "$APP/Contents/Info.plist" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
  <key>CFBundleName</key><string>SinMdReader</string>
  <key>CFBundleDisplayName</key><string>SinMdReader</string>
  <key>CFBundleIdentifier</key><string>com.claudesiniakov.sinmdreader</string>
  <key>CFBundleExecutable</key><string>SinMdReader</string>
  <key>CFBundlePackageType</key><string>APPL</string>
  <key>CFBundleIconFile</key><string>AppIcon</string>
  <key>CFBundleShortVersionString</key><string>${VERSION}</string>
  <key>CFBundleVersion</key><string>${BUILD_NUMBER}</string>
  <key>CFBundleDevelopmentRegion</key><string>ru</string>
  <key>CFBundleLocalizations</key><array><string>ru</string><string>en</string></array>
  <key>LSMinimumSystemVersion</key><string>14.0</string>
  <key>LSApplicationCategoryType</key><string>public.app-category.productivity</string>
  <key>NSHighResolutionCapable</key><true/>
  <key>NSHumanReadableCopyright</key><string>© claudesiniakov</string>
  <key>UTExportedTypeDeclarations</key>
  <array>
    <dict>
      <key>UTTypeIdentifier</key><string>com.claudesiniakov.sinmdreader.tab</string>
      <key>UTTypeConformsTo</key><array><string>public.data</string></array>
    </dict>
    <dict>
      <key>UTTypeIdentifier</key><string>com.claudesiniakov.sinmdreader.note</string>
      <key>UTTypeConformsTo</key><array><string>public.data</string></array>
    </dict>
  </array>
  <key>CFBundleDocumentTypes</key>
  <array>
    <dict>
      <key>CFBundleTypeName</key><string>Markdown</string>
      <key>CFBundleTypeRole</key><string>Editor</string>
      <key>LSHandlerRank</key><string>Alternate</string>
      <key>LSItemContentTypes</key>
      <array>
        <string>net.daringfireball.markdown</string>
        <string>public.plain-text</string>
      </array>
    </dict>
  </array>
</dict>
</plist>
PLIST

printf 'APPL????' > "$APP/Contents/PkgInfo"

# Подпись — scripts/sign-app.sh: ad hoc по умолчанию, постоянным сертификатом при SIGN_IDENTITY.
# Подписываем и упаковываем во временной папке: если репозиторий лежит в синхронизируемой
# папке (iCloud «Документы»), File Provider снова вешает на бандл FinderInfo, и codesign падает.
STAGE="$(mktemp -d)"
trap 'rm -rf "$STAGE"' EXIT
ditto "$APP" "$STAGE/SinMdReader.app"
./scripts/sign-app.sh "$STAGE/SinMdReader.app"
ditto -c -k --keepParent "$STAGE/SinMdReader.app" build/SinMdReader.zip
rm -rf "$APP"
ditto "$STAGE/SinMdReader.app" "$APP"
# Контрольная сумма: по ней проверяют скачанный архив.
(cd build && shasum -a 256 SinMdReader.zip > SinMdReader.zip.sha256)
echo "Готово: $APP и build/SinMdReader.zip (версия $VERSION, сборка $BUILD_NUMBER)"
