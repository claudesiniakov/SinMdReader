# Общие проверки автоматической публикации для штатных скриптов подписи.
verify_release_commit() {
  local tag_object tagged_commit
  tag_object=$(gh api "repos/$REPO/git/ref/tags/$TAG" --jq '.object | select(.type == "tag") | .sha') || return 1
  [[ -n "$tag_object" ]] || return 1
  tagged_commit=$(gh api "repos/$REPO/git/tags/$tag_object" \
    --jq '.object | select(.type == "commit") | .sha') || return 1
  if [[ "$tagged_commit" != "$SINMD_SIGN_EXPECTED_COMMIT" ]]; then
    echo "Тег $TAG не указывает на выбранный коммит." >&2
    return 1
  fi
}

release_signing_assets() {
  local release_id
  release_id=$(gh release view "$TAG" -R "$REPO" --json databaseId --jq .databaseId) || return 1
  gh api "repos/$REPO/releases/$release_id" --jq '
    def digest($name): [.assets[] | select(.name == $name and .state == "uploaded") | .digest][0] // "";
    [.draft, digest("SinMdReader.zip"), digest("SinMdReader.zip.sig")] | join("|")'
}

publish_signed_release() {
  local folder=$1 archive_hash signature_hash assets draft remote_archive remote_signature
  local checksum=(shasum -a 256)
  if command -v sha256sum > /dev/null; then checksum=(sha256sum); fi
  archive_hash=$("${checksum[@]}" "$folder/$ARCHIVE") || return 1
  signature_hash=$("${checksum[@]}" "$folder/$ARCHIVE.sig") || return 1
  archive_hash="sha256:${archive_hash%% *}"
  signature_hash="sha256:${signature_hash%% *}"

  verify_release_commit || return 1
  assets=$(release_signing_assets) || return 1
  IFS='|' read -r draft remote_archive remote_signature <<< "$assets"
  if [[ "$remote_archive" != "$archive_hash" ]]; then
    echo "Архив $TAG на GitHub изменился во время подписи." >&2
    return 1
  fi
  if [[ "$draft" == true && -z "$remote_signature" ]]; then
    # При параллельной работе GitHub примет один файл с этим именем.
    # Если его уже загрузила другая машина, ниже сверяем обе контрольные суммы.
    if ! gh release upload "$TAG" -R "$REPO" "$folder/$ARCHIVE.sig"; then
      echo "Не удалось загрузить подпись, проверяем состояние релиза."
    fi
  fi

  verify_release_commit || return 1
  assets=$(release_signing_assets) || return 1
  IFS='|' read -r draft remote_archive remote_signature <<< "$assets"
  if [[ "$remote_archive" != "$archive_hash" || "$remote_signature" != "$signature_hash" ]]; then
    echo "Архив и подпись $TAG на GitHub не совпадают с проверенными файлами." >&2
    return 1
  fi
  if [[ "$draft" == true ]]; then
    gh release edit "$TAG" -R "$REPO" --draft=false --latest || return 1
  fi
}
