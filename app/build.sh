#!/bin/sh
# Builds the editor page, then the app, then assembles SinMdReader.app.
set -e
cd "$(dirname "$0")/.."
root="$(pwd)"

echo "— страница редактора"
npx vite build --config vite.editor.config.js

echo "— рендер диаграмм"
mkdir -p app/Resources
cp node_modules/@dskripchenko/diagrams/dist/index.cjs app/Resources/diagrams.cjs
cp node_modules/@dskripchenko/diagrams/LICENSE app/Resources/diagrams-LICENSE.txt

echo "— сборка приложения"
cd app
swift build -c release

app="$root/app/build/SinMdReader.app"
rm -rf "$app"
mkdir -p "$app/Contents/MacOS" "$app/Contents/Resources"
cp .build/release/SinMdReader "$app/Contents/MacOS/SinMdReader"
cp Info.plist "$app/Contents/Info.plist"
cp -R Resources/. "$app/Contents/Resources/"
printf 'APPL????' > "$app/Contents/PkgInfo"
codesign --force --deep --sign - "$app" >/dev/null 2>&1 || true

echo "готово: $app"
