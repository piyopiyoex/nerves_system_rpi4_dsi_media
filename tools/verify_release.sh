#!/usr/bin/env bash
# SPDX-FileCopyrightText: None
# SPDX-License-Identifier: CC0-1.0
set -euo pipefail
fail() { printf 'エラー: %s\n' "$*" >&2; exit 1; }
app=$(sed -n 's/^  @app :\([a-z0-9_]*\)$/\1/p' mix.exs)
[[ "$app" =~ ^nerves_system_rpi[34]$ ]] || fail "対象 Mix app を確認できません"
repo="piyopiyoex/${app}_dsi_media"
version=$(tr -d '\r\n' < VERSION)
[[ "$version" =~ ^[0-9]+\.[0-9]+\.[0-9]+-dsi-media\.(0|[1-9][0-9]*)$ ]] || fail "VERSION が不正です"
tag="v$version"
published=$(gh release view "$tag" --repo "$repo" --json isDraft,tagName --jq "(.isDraft == false and .tagName == \"$tag\")")
[[ "$published" == true ]] || fail "公開済み Release ではありません"
refs=$(git ls-remote "https://github.com/$repo.git" "refs/tags/$tag" "refs/tags/$tag^{}")
commit=$(printf '%s\n' "$refs" | awk -v ref="refs/tags/$tag^{}" '$2 == ref {print $1}')
[[ -n "$commit" ]] || fail "公開タグは注釈付きタグである必要があります"
[[ "$(git rev-parse HEAD)" == "$commit" && -z "$(git status --porcelain)" ]] || fail "公開タグの commit を clean な状態で checkout してください"
mkdir -p deploy
tmp=$(mktemp -d "$PWD/deploy/.verify-release.XXXXXX")
trap 'rm -rf "$tmp"' EXIT
gh release download "$tag" --repo "$repo" --dir "$tmp" --pattern "$app-portable-$version-*.tar.gz" --pattern SHA256SUMS
cd "$tmp"
shopt -s nullglob
archives=("$app-portable-$version-"*.tar.gz)
[[ "${#archives[@]}" == 1 && -s "${archives[0]}" ]] || fail "portable archive が一意ではありません"
[[ -f SHA256SUMS ]] || fail "SHA256SUMS がありません"
# 未知のパスを含む manifest を sha256sum に渡さない。
[[ "$(wc -l < SHA256SUMS)" == 1 ]] || fail "SHA256SUMS の行数が不正です"
read -r digest name < SHA256SUMS
[[ "$digest" =~ ^[[:xdigit:]]{64}$ && "$name" == "${archives[0]}" ]] || fail "SHA256SUMS と archive が一致しません"
printf '%s  %s\n' "$digest" "$name" | sha256sum --strict --check
tar -tzf "$name" >/dev/null
printf '公開 artifact を確認しました: %s/%s (%s)\n' "$repo" "$tag" "$commit"
