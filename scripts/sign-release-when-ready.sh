#!/usr/bin/env bash
# Запуск на Mac или сервере до окончания сборки явно выбранного релиза.
set -euo pipefail
cd "$(dirname "$0")/.."

repo=claudesiniakov/SinMdReader
tag="${1:-}"
commit="${2:-}"
action="${3:-}"
if [[ ! "$tag" =~ ^v[0-9]+\.[0-9]+\.[0-9]+$ ]] || [[ ! "$commit" =~ ^[0-9a-f]{40}$ ]] ||
   [[ -n "$action" && "$action" != --push ]] || (( $# > 3 )); then
  echo "Использование: bash scripts/sign-release-when-ready.sh vX.Y.Z <полный SHA коммита> [--push]" >&2
  exit 2
fi

case "$(uname -s)" in
  Darwin) signer=scripts/sign-release.sh ;;
  Linux) signer=scripts/sign-release-server.sh ;;
  *) echo "Автоподпись поддерживается на macOS и Linux." >&2; exit 2 ;;
esac

gh api user --jq .login > /dev/null
if [[ "$action" == --push ]]; then
  if [[ "$(git cat-file -t "refs/tags/$tag")" != tag ]] ||
     [[ "$(git rev-parse "refs/tags/$tag^{commit}")" != "$commit" ]]; then
    echo "Локальный аннотированный тег $tag должен указывать на выбранный коммит." >&2
    exit 1
  fi
  git -c credential.helper= -c 'credential.helper=!gh auth git-credential' \
    push "https://github.com/$repo.git" "refs/tags/$tag:refs/tags/$tag"
fi

deadline=$((SECONDS + 45 * 60))
echo "Ожидаем CI для $tag ($commit)"
while (( SECONDS < deadline )); do
  if conclusion=$(gh run list -R "$repo" --workflow ci.yml --branch "$tag" --event push --limit 10 \
      --json headSha,status,conclusion \
      --jq "map(select(.headSha == \"$commit\")) | first | select(.status == \"completed\") | .conclusion"); then
    case "$conclusion" in
      success) exec env SINMD_SIGN_EXPECTED_COMMIT="$commit" bash "$signer" "$tag" --confirm ;;
      "") ;;
      *) echo "CI для $tag завершился со статусом $conclusion." >&2; exit 1 ;;
    esac
  fi
  sleep 15
done
echo "За 45 минут не получен результат CI для $tag ($commit)." >&2
exit 1
