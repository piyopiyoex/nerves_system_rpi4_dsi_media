#!/usr/bin/env bash
# SPDX-FileCopyrightText: None
# SPDX-License-Identifier: CC0-1.0

set -euo pipefail

fail() { printf 'エラー: %s\n' "$*" >&2; exit 1; }
mode=${1:-}
[[ $# -eq 1 && "$mode" =~ ^(notes|check|tag)$ ]] || fail "usage: bash tools/release_github.sh {notes|check|tag}"
[[ -f VERSION && -f CHANGELOG.md && -f mix.exs ]] || fail "リポジトリルートで実行してください"
version=$(tr -d '\r\n' < VERSION)
[[ "$version" =~ ^([0-9]+\.[0-9]+)\.[0-9]+-dsi-media\.(0|[1-9][0-9]*)$ ]] || fail "VERSION の形式が不正です: $version"
tag="v$version"
branch="v${BASH_REMATCH[1]}"
repo=$(sed -n 's/^  @github_repository "\([^"]*\)"$/\1/p' mix.exs)
[[ "$repo" =~ ^piyopiyoex/nerves_system_rpi[34]_dsi_media$ ]] || fail "GitHub repository を確認できません"

notes=$(awk -v tag="$tag" '
    /^## / {
        if (found) exit
        if ($2 == tag) { found = 1; next }
    }
    found { print }
    END { if (!found) exit 1 }
' CHANGELOG.md) || fail "CHANGELOG.md に $tag がありません"
[[ -n "$(printf '%s' "$notes" | tr -d '[:space:]')" ]] || fail "リリースノートが空です"
if [[ "$mode" == notes ]]; then
    printf '%s\n' "$notes"
    exit 0
fi

for cmd in git gh; do
    command -v "$cmd" >/dev/null || fail "必要なコマンドがありません: $cmd"
done
[[ "$(git branch --show-current)" == "$branch" ]] || fail "$branch ブランチに切り替えてください"
[[ -z "$(git status --porcelain)" ]] || fail "作業ツリーが clean ではありません"

check_origin() {
    case "$1" in
        "https://github.com/$repo"|"https://github.com/$repo.git"|"git@github.com:$repo"|"git@github.com:$repo.git"|"ssh://git@github.com/$repo"|"ssh://git@github.com/$repo.git") ;;
        *) fail "origin が対象 repository と一致しません: $1" ;;
    esac
}
check_origin "$(git config --get-all remote.origin.url)"
push_url=$(git config --get-all remote.origin.pushurl || true)
[[ -z "$push_url" ]] || check_origin "$push_url"

head=$(git rev-parse HEAD)
refs=$(git ls-remote origin "refs/heads/$branch" "refs/tags/$tag") || fail "origin の確認に失敗しました"
remote_head=$(printf '%s\n' "$refs" | awk -v ref="refs/heads/$branch" '$2 == ref { print $1 }')
[[ "$head" == "$remote_head" ]] || fail "$branch が origin/$branch と一致しません"
remote_tag=$(printf '%s\n' "$refs" | awk -v ref="refs/tags/$tag" '$2 == ref { print $1 }')
[[ -z "$remote_tag" ]] || fail "リモートタグ $tag は既に存在します。既存タグは上書きしません"

local_tag=false
if git show-ref --verify --quiet "refs/tags/$tag"; then
    [[ "$(git cat-file -t "refs/tags/$tag")" == tag ]] || fail "既存ローカルタグが注釈付きタグではありません"
    [[ "$(git rev-list -n 1 "refs/tags/$tag")" == "$head" ]] || fail "既存ローカルタグが別の commit を指しています"
    local_tag=true
fi

# API のエラーを「release が存在しない」と解釈しない。
gh auth status >/dev/null 2>&1 || fail "GitHub CLI が未認証です"
releases=$(gh api --paginate "repos/$repo/releases?per_page=100" --jq '.[].tag_name') || fail "GitHub Releases の確認に失敗しました"
if grep -Fxq "$tag" <<< "$releases"; then
    fail "GitHub Release $tag は既に存在します"
fi

# マージ後のブランチ push CI を対象にする。PR の成功だけではタグを作らない。
ci=$(gh api "repos/$repo/actions/workflows/ci.yml/runs?head_sha=$head&branch=$branch&event=push&per_page=100" --jq '.workflow_runs | sort_by(.run_number, .run_attempt) | last | .conclusion // "pending"') || fail "CI の確認に失敗しました"
[[ "$ci" == success ]] || fail "$branch の HEAD の CI が成功していません: $ci"

printf '対象: %s/%s\ncommit: %s\nCI: %s\n' "$repo" "$tag" "$head" "$ci"
if [[ "$mode" == check ]]; then
    printf '確認完了。タグを push するには just release-github を実行してください。\n'
    exit 0
fi

printf 'タグを push して draft release 用 CI を開始しますか？ [y/N] '
IFS= read -r answer || fail "確認が必要です"
case "$answer" in y|Y|yes|YES) ;; *) fail "中止しました" ;; esac
[[ "$(git rev-parse HEAD)" == "$head" && -z "$(git status --porcelain)" ]] || fail "確認後に作業ツリーが変更されました"
if [[ "$local_tag" == false ]]; then
    git tag -a "$tag" "$head" -m "Nerves system $tag"
fi
git push origin "refs/tags/$tag"
printf 'タグを push しました。CI: https://github.com/%s/actions\n' "$repo"
