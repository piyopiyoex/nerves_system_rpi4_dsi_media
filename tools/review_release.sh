#!/usr/bin/env bash
# SPDX-FileCopyrightText: None
# SPDX-License-Identifier: CC0-1.0

set -euo pipefail
fail() { printf 'エラー: %s\n' "$*" >&2; exit 1; }
mode=${1:-}
[[ $# -ge 1 && $# -le 2 && "$mode" =~ ^(status|download|verify|review|license-review|source-prepare)$ ]] || fail "usage: bash tools/review_release.sh {status|download|verify|review|license-review|source-prepare} [out]"
[[ -f VERSION && -f mix.exs ]] || fail "リポジトリルートで実行してください"
version=$(tr -d '\r\n' < VERSION)
[[ "$version" =~ ^[0-9]+\.[0-9]+\.[0-9]+-dsi-media\.(0|[1-9][0-9]*)$ ]] || fail "VERSION の形式が不正です"
tag="v$version"
repo=$(sed -n 's/^  @github_repository "\([^"]*\)"$/\1/p' mix.exs)
[[ "$repo" =~ ^piyopiyoex/(nerves_system_rpi[34])_dsi_media$ ]] || fail "GitHub repository を確認できません"
app=${BASH_REMATCH[1]}
out=${2:-deploy/release-review/$tag}
for cmd in git gh sha256sum tar; do
    command -v "$cmd" >/dev/null || fail "必要なコマンドがありません: $cmd"
done
case "$(git config --get-all remote.origin.url)" in
    "https://github.com/$repo"|"https://github.com/$repo.git"|"git@github.com:$repo"|"git@github.com:$repo.git"|"ssh://git@github.com/$repo"|"ssh://git@github.com/$repo.git") ;;
    *) fail "origin が対象 repository と一致しません" ;;
esac

# 注釈付きタグの場合はタグオブジェクトではなく commit を使用する。
refs=$(git ls-remote origin "refs/tags/$tag" "refs/tags/$tag^{}") || fail "タグの取得に失敗しました"
head=$(awk -v ref="refs/tags/$tag^{}" '$2 == ref {print $1}' <<< "$refs")
if [[ -z "$head" ]]; then
    head=$(awk -v ref="refs/tags/$tag" '$2 == ref {print $1}' <<< "$refs")
fi
[[ "$head" =~ ^[0-9a-f]{40}$ ]] || fail "リモートタグ $tag が見つかりません"
ci=$(gh api "repos/$repo/actions/workflows/ci.yml/runs?head_sha=$head&branch=$tag&event=push&per_page=100" --jq '.workflow_runs | sort_by(.run_number, .run_attempt) | last | .conclusion // "pending"') || fail "タグ CI の確認に失敗しました"
printf '対象: %s/%s\ncommit: %s\nCI: %s\n' "$repo" "$tag" "$head" "$ci"
[[ "$ci" == success ]] || fail "タグ CI が成功していません"

metadata=$(gh release view "$tag" -R "$repo" --json tagName,isDraft,isPrerelease,url,assets --jq '([.tagName,.isDraft,.isPrerelease,.url] | @tsv), (.assets[] | [.name,.digest,.size,.state] | @tsv)') || fail "Release の取得に失敗しました"
mapfile -t rows <<< "$metadata"
IFS=$'\t' read -r release_tag draft prerelease url <<< "${rows[0]}"
[[ "$release_tag" == "$tag" && "$draft" =~ ^(true|false)$ && "$prerelease" =~ ^(true|false)$ ]] || fail "Release metadata が不正です"
printf 'Draft: %s\nPrerelease: %s\nURL: %s\n' "$draft" "$prerelease" "$url"

declare -A digests sizes
portable=""
for row in "${rows[@]:1}"; do
    IFS=$'\t' read -r name digest size state <<< "$row"
    printf 'Asset: %s (%s bytes, %s)\n' "$name" "$size" "$state"
    case "$name" in
        SHA256SUMS|legal-info.SHA256SUMS|buildroot-legal-info.tar.gz) ;;
        "$app-portable-$version-"*.tar.gz)
            [[ "$name" =~ ^[a-zA-Z0-9._-]+$ && -z "$portable" ]] || fail "portable artifact が不正または複数あります"
            portable="$name"
            ;;
        *) printf '追加 asset は別途レビューしてください: %s\n' "$name"; continue ;;
    esac
    [[ "$state" == uploaded && "$digest" =~ ^sha256:[a-f0-9]{64}$ && "$size" =~ ^[1-9][0-9]*$ ]] || fail "asset metadata が不正です: $name"
    [[ -z "${digests[$name]+x}" ]] || fail "asset が重複しています: $name"
    digests[$name]=${digest#sha256:}
    sizes[$name]=$size
done
[[ -n "$portable" ]] || fail "portable artifact がありません"
files=("$portable" SHA256SUMS buildroot-legal-info.tar.gz legal-info.SHA256SUMS)
for name in "${files[@]}"; do
    [[ -n "${digests[$name]+x}" ]] || fail "必要な asset がありません: $name"
done
[[ "$mode" != status ]] || exit 0

# ダウンロード中のファイルを完成済みファイルとして扱わない。
tmp=""
trap 'if [[ -n "$tmp" ]]; then rm -rf -- "$tmp"; fi' EXIT
check_file() {
    local path=$1 name=$2 sum
    [[ -f "$path" && ! -L "$path" ]] || fail "通常ファイルがありません: $path"
    [[ "$(stat -c %s -- "$path")" == "${sizes[$name]}" ]] || fail "サイズ不一致: $path (確認後、必要なら手動で削除してください)"
    sum=$(sha256sum -- "$path")
    [[ "${sum%% *}" == "${digests[$name]}" ]] || fail "GitHub SHA-256 不一致: $path (確認後、必要なら手動で削除してください)"
    printf 'SHA-256 OK: %s\n' "$name"
}

download() {
    mkdir -p -- "$out"
    tmp=$(mktemp -d "$out/.download.XXXXXX")
    for name in "${files[@]}"; do
        if [[ -e "$out/$name" || -L "$out/$name" ]]; then
            printf '既存ファイルを使用: %s\n' "$name"
        else
            gh release download "$tag" -R "$repo" --pattern "$name" --dir "$tmp"
            check_file "$tmp/$name" "$name"
            # ハードリンクによる配置は既存ファイルを上書きしない。
            ln -- "$tmp/$name" "$out/$name"
            rm -- "$tmp/$name"
        fi
    done
    rm -rf -- "$tmp"
    tmp=""
}

verify_manifest() {
    local manifest=$1 name=$2
    local -a lines
    mapfile -t lines < "$out/$manifest"
    # CI が生成した単一の checksum 行だけを許可する。任意の path は読まない。
    [[ "${#lines[@]}" -eq 1 && "${lines[0]}" == "${digests[$name]}  $name" ]] || fail "checksum manifest 不一致: $manifest"
    printf 'Manifest OK: %s\n' "$manifest"
}

verify() {
    for name in "${files[@]}"; do
        check_file "$out/$name" "$name"
    done
    verify_manifest SHA256SUMS "$portable"
    verify_manifest legal-info.SHA256SUMS buildroot-legal-info.tar.gz
}

case "$mode" in
    download) download; verify ;;
    verify) verify ;;
    license-review|source-prepare)
        command -v elixir >/dev/null || fail "Elixir が必要です"
        if [[ "$mode" == source-prepare ]]; then
            command -v curl >/dev/null || fail "curl が必要です"
        fi
        download
        verify
        action=review
        [[ "$mode" != source-prepare ]] || action=prepare
        elixir "$(dirname "${BASH_SOURCE[0]}")/run_license_review.exs" "$action" "$out" "$portable" "$repo" "$tag" "$head"
        ;;
    review)
        download
        verify
        # 必要なテキストだけを標準出力に展開し、archive 内の path を書き出さない。
        tmp=$(mktemp -d "$out/.review.XXXXXX")
        for name in README manifest.csv host-manifest.csv; do
            tar -xOzf "$out/buildroot-legal-info.tar.gz" -- "./$name" > "$tmp/$name"
            [[ -s "$tmp/$name" ]] || fail "レビュー資料が空です: $name"
        done
        {
            printf 'Repository: %s\nTag: %s\nCommit: %s\n' "$repo" "$tag" "$head"
            for name in README manifest.csv host-manifest.csv; do
                printf '\n=== %s ===\n' "$name"
                cat "$tmp/$name"
            done
        } > "$tmp/review.txt"
        # 既存レポートは今回の検証結果で置き換える。archive は変更しない。
        mv -fT -- "$tmp/review.txt" "$out/review.txt"
        cat "$out/review.txt"
        printf '\n保存先: %s/review.txt\n' "$out"
        printf '対応ソース・ライセンス・実機検証の承認と公開は手動で行ってください。\n'
        ;;
esac
