#!/usr/bin/env bash
# SPDX-FileCopyrightText: None
# SPDX-License-Identifier: CC0-1.0
set -euo pipefail

fail() { printf 'エラー: %s\n' "$*" >&2; exit 1; }
mode=${1:-}
case "$mode:$#" in
    setup:1|check:1|check-merge-policy:1|enforce-merge-policy:1|diff:2|update:2|audit:1|audit:2) ;;
    *) fail "usage: bash tools/upstream.sh {setup|check|check-merge-policy|enforce-merge-policy|diff TAG|update TAG|audit [TAG]}" ;;
esac
[[ -f VERSION && -f mix.exs && "$(git rev-parse --show-toplevel)" == "$(pwd -P)" ]] || fail "repository root で実行してください"
app=$(sed -n 's/^  @app :\([a-z0-9_]*\)$/\1/p' mix.exs)
[[ "$app" =~ ^nerves_system_rpi[34]$ ]] || fail "対象 Mix app を確認できません"
repo="piyopiyoex/${app}_dsi_media"
upstream="nerves-project/$app"
version=$(tr -d '\r\n' < VERSION)
[[ "$version" =~ ^([0-9]+\.[0-9]+\.[0-9]+)-dsi-media\.(0|[1-9][0-9]*)$ ]] || fail "VERSION の形式が不正です: $version"
base="v${BASH_REMATCH[1]}"
branch="${base%.*}"

valid_tag() { [[ "$1" =~ ^v(0|[1-9][0-9]*)\.(0|[1-9][0-9]*)\.(0|[1-9][0-9]*)$ ]]; }
check_url() {
    case "$1" in
        "https://github.com/$2"|"https://github.com/$2.git"|"git@github.com:$2"|"git@github.com:$2.git"|"ssh://git@github.com/$2"|"ssh://git@github.com/$2.git") ;;
        *) fail "remote が $2 と一致しません: $1" ;;
    esac
}
check_upstream() { check_url "$(git config --get-all remote.upstream.url)" "$upstream"; }
fetch_tag() {
    valid_tag "$1" || fail "上流タグは vMAJOR.MINOR.PATCH を指定してください: $1"
    # 別名前空間を使い、既存タグを強制更新しない。
    git fetch --no-tags upstream "refs/tags/$1:refs/tags/upstream/$1"
    git rev-parse --verify "refs/tags/upstream/$1^{commit}" >/dev/null
}
newer() {
    [[ "$1" != "$2" && "$(printf '%s\n%s\n' "$1" "$2" | sort -V | tail -n 1)" == "$2" ]]
}
# GitHub の設定変更は明示的な enforce 操作に限定する。
merge_policy() {
    gh repo view "$repo" --json mergeCommitAllowed,squashMergeAllowed,rebaseMergeAllowed \
        --jq '.mergeCommitAllowed == true and .squashMergeAllowed == false and .rebaseMergeAllowed == false'
}
check_merge_policy() {
    local allowed
    allowed=$(merge_policy) || fail "GitHub の merge 設定を確認できません: $repo"
    [[ "$allowed" == true ]] || fail "$repo は merge commit のみ許可してください: just upstream-enforce-merge-policy"
    printf 'Merge policy: %s (merge commit only)\n' "$repo"
}
if [[ "$mode" == check-merge-policy || "$mode" == enforce-merge-policy ]]; then
    check_url "$(git config --get-all remote.origin.url)" "$repo"
    if [[ "$mode" == enforce-merge-policy ]]; then
        allowed=$(merge_policy) || fail "GitHub の merge 設定を確認できません: $repo"
        case "$allowed" in
            true) ;;
            false)
                gh repo edit "$repo" --enable-merge-commit=true \
                    --enable-squash-merge=false --enable-rebase-merge=false \
                    || fail "GitHub の merge 設定を変更できません: $repo"
                ;;
            *) fail "GitHub の merge 設定の応答が不正です: $repo" ;;
        esac
    fi
    check_merge_policy
    exit 0
fi
if [[ "$mode" == setup ]]; then
    check_url "$(git config --get-all remote.origin.url)" "$repo"
    check_merge_policy
    if git remote | grep -Fxq upstream; then
        check_upstream
    else
        git remote add upstream "https://github.com/$upstream.git"
    fi
    # fork 内の PR が公式 repository に向かわないようにする。
    gh repo set-default "$repo" || fail "GitHub CLI の既定 repository を設定できません"
    [[ "$(gh repo set-default --view)" == "$repo" ]] || fail "GitHub CLI の既定 repository が $repo と一致しません"
    printf 'upstream: %s\nGitHub CLI default: %s\n' "$(git config --get remote.upstream.url)" "$repo"
    exit 0
fi
check_upstream
if [[ "$mode" == check ]]; then
    latest=$(gh api "repos/$upstream/releases/latest" --jq '.tag_name')
    valid_tag "$latest" || fail "上流の最新 release が安定版の形式ではありません: $latest"
    printf '現在の上流ベース: %s\n最新の上流 release: %s\n' "$base" "$latest"
    if newer "$base" "$latest"; then
        printf '次の確認: just upstream-diff %s\n' "$latest"
    else
        printf '新しい安定版はありません。\n'
    fi
    exit 0
fi

target=${2:-$base}
valid_tag "$target" || fail "上流タグは vMAJOR.MINOR.PATCH を指定してください"
if [[ "$mode" == audit ]]; then
    fetch_tag "$target"
    git merge-base --is-ancestor "refs/tags/upstream/$target" HEAD || fail "$target の履歴が HEAD に含まれていません（merge commit を確認）"
    printf '\n--- 上流からの独自差分（HEAD と作業ツリー） ---\n'
    git --no-pager diff --stat "refs/tags/upstream/$target"
    git --no-pager diff "refs/tags/upstream/$target"
    exit 0
fi
newer "$base" "$target" || fail "$base より新しい上流タグを指定してください"
if [[ "$mode" == diff ]]; then
    fetch_tag "$base"
    fetch_tag "$target"
    git merge-base --is-ancestor "refs/tags/upstream/$base" "refs/tags/upstream/$target" || fail "上流タグ間に祖先関係がありません"
    git --no-pager log --oneline "refs/tags/upstream/$base..refs/tags/upstream/$target"
    git --no-pager diff --stat "refs/tags/upstream/$base" "refs/tags/upstream/$target"
    git --no-pager diff "refs/tags/upstream/$base" "refs/tags/upstream/$target"
    exit 0
fi

# update: 作業ツリーと origin の保守ブランチ先端を確認してから変更する。
[[ "$(git branch --show-current)" == "$branch" ]] || fail "$branch から開始してください"
[[ -z "$(git status --porcelain)" ]] || fail "作業ツリーが clean ではありません"
[[ ! -e "$(git rev-parse --git-path MERGE_HEAD)" && ! -d "$(git rev-parse --git-path rebase-merge)" && ! -d "$(git rev-parse --git-path rebase-apply)" ]] || fail "進行中の Git 操作を終了してください"
check_url "$(git config --get-all remote.origin.url)" "$repo"
check_merge_policy
head=$(git rev-parse HEAD)
next_branch="${target%.*}"
work_branch="update-upstream-$target"
refs=$(git ls-remote origin "refs/heads/$branch" "refs/heads/$next_branch")
remote_head=$(printf '%s\n' "$refs" | awk -v ref="refs/heads/$branch" '$2 == ref {print $1}')
[[ "$head" == "$remote_head" ]] || fail "$branch が origin の先端と一致しません。git pull --ff-only で更新してください"
if git show-ref --verify --quiet "refs/heads/$work_branch"; then
    fail "$work_branch が既に存在します。既存の作業を確認してください"
fi
existing_work=$(git ls-remote origin "refs/heads/$work_branch")
[[ -z "$existing_work" ]] || fail "origin に $work_branch が既に存在します"
if [[ "$next_branch" != "$branch" ]]; then
    remote_next=$(printf '%s\n' "$refs" | awk -v ref="refs/heads/$next_branch" '$2 == ref {print $1}')
    [[ -z "$remote_next" || "$remote_next" == "$head" ]] || fail "origin/$next_branch には別の変更があります。手動で統合方針を確認してください"
    if git show-ref --verify --quiet "refs/heads/$next_branch"; then
        [[ "$(git rev-parse "refs/heads/$next_branch")" == "$head" ]] || fail "$next_branch には別の変更があります"
    fi
fi
stable=$(gh api "repos/$upstream/releases/tags/$target" --jq '(.draft == false and .prerelease == false)')
[[ "$stable" == true ]] || fail "$target は公開済みの安定版ではありません"
fetch_tag "$base"
fetch_tag "$target"
git merge-base --is-ancestor "refs/tags/upstream/$base" HEAD || fail "現在の上流ベースが HEAD に含まれていません"
git merge-base --is-ancestor "refs/tags/upstream/$base" "refs/tags/upstream/$target" || fail "上流タグ間に祖先関係がありません"
if git merge-base --is-ancestor "refs/tags/upstream/$target" HEAD; then
    fail "$target は既に HEAD の履歴に含まれています"
fi
if [[ "$next_branch" != "$branch" ]] && ! git show-ref --verify --quiet "refs/heads/$next_branch"; then
    git branch "$next_branch" "$head"
fi
git switch -c "$work_branch" "$head"
printf '作業ブランチ: %s / PR の base: %s / 次の VERSION: %s-dsi-media.0\n' "$work_branch" "$next_branch" "${target#v}"
if ! git merge --no-ff --no-commit "refs/tags/upstream/$target"; then
    printf '\n自動解決しません。git status で競合を確認し、解決するか git merge --abort で中止してください。\n' >&2
    exit 1
fi
printf '\nmerge は未コミットです。設定・VERSION・CHANGELOG・CI を確認し、git add と git commit で完了してください。\n'
printf 'push・PR・release は自動実行しません。docs/upstream-maintenance.md を参照してください。\n'
