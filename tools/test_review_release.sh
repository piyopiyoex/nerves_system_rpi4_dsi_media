#!/usr/bin/env bash
# SPDX-FileCopyrightText: None
# SPDX-License-Identifier: CC0-1.0

set -euo pipefail
helper="$(pwd)/tools/review_release.sh"
tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT
export GIT_CONFIG_NOSYSTEM=1 GIT_CONFIG_GLOBAL=/dev/null
export GIT_AUTHOR_NAME=Test GIT_AUTHOR_EMAIL=test@example.invalid
export GIT_COMMITTER_NAME=Test GIT_COMMITTER_EMAIL=test@example.invalid
export GIT_TERMINAL_PROMPT=0
mkdir -p "$tmp/bin" "$tmp/assets" "$tmp/legal"
export MOCK_ASSETS="$tmp/assets" MOCK_LOG="$tmp/download.log"
export PATH="$tmp/bin:$PATH"
cat > "$tmp/bin/gh" <<'MOCK'
#!/usr/bin/env bash
set -euo pipefail
case "$1 $2" in
    'api '*) [[ "$2" == *"head_sha=$MOCK_HEAD&branch=$MOCK_TAG&event=push"* ]]; echo "${MOCK_CI:-success}" ;;
    'release view')
        printf '%s\ttrue\ttrue\thttps://example.invalid/release\n' "$MOCK_TAG"
        for f in "$MOCK_ASSETS"/*; do
            name=$(basename "$f")
            [[ "$name" != "${MOCK_MISSING:-}" ]] || continue
            sum=$(sha256sum -- "$f")
            printf '%s\tsha256:%s\t%s\tuploaded\n' "$name" "${sum%% *}" "$(stat -c %s "$f")"
        done
        ;;
    'release download')
        [[ "$3" == "$MOCK_TAG" && "$6" == --pattern && "$8" == --dir ]]
        printf '%s\n' "$7" >> "$MOCK_LOG"
        cp -- "$MOCK_ASSETS/$7" "$9/$7"
        ;;
    *) exit 1 ;;
esac
MOCK
chmod +x "$tmp/bin/gh"
git init -q --bare "$tmp/remote.git"
git init -q -b v2.1 "$tmp/work"
cd "$tmp/work"
repo=piyopiyoex/nerves_system_rpi3_dsi_media
url="https://github.com/$repo"
git config "url.$tmp/remote.git.insteadOf" "$url"
git remote add origin "$url"
printf '2.1.0-dsi-media.0\n' > VERSION
printf '  @github_repository "%s"\n' "$repo" > mix.exs
git add .
git commit -qm initial
export MOCK_TAG=v2.1.0-dsi-media.0 MOCK_HEAD
MOCK_HEAD=$(git rev-parse HEAD)
git tag -a "$MOCK_TAG" -m test
git push -q origin v2.1 "refs/tags/$MOCK_TAG"

portable=nerves_system_rpi3-portable-2.1.0-dsi-media.0-ABC1234.tar.gz
printf 'Review README\n' > "$tmp/legal/README"
header='PACKAGE,VERSION,LICENSE,LICENSE FILES,SOURCE ARCHIVE,SOURCE SITE,DEPENDENCIES WITH LICENSES'
printf '%s\n%s\n' "$header" 'target manifest,1,unknown,,missing.tar.gz,https://example.invalid,' > "$tmp/legal/manifest.csv"
printf '%s\n%s\n' "$header" 'host manifest,1,MIT,COPYING,not saved,not saved,' > "$tmp/legal/host-manifest.csv"
printf 'BR2_SHARED_LIBS=y\n# BR2_PACKAGE_FFMPEG_NONFREE is not set\n' > "$tmp/legal/buildroot.config"
tar -czf "$MOCK_ASSETS/buildroot-legal-info.tar.gz" -C "$tmp/legal" .
tar -czf "$MOCK_ASSETS/$portable" -C "$tmp/work" VERSION
(cd "$MOCK_ASSETS" && sha256sum "$portable" > SHA256SUMS && sha256sum buildroot-legal-info.tar.gz > legal-info.SHA256SUMS)
expect_fail() {
    if "$@" > "$tmp/stdout" 2> "$tmp/stderr"; then
        printf 'Expected failure: %s\n' "$*" >&2
        exit 1
    fi
}
bash "$helper" status
[[ ! -e "$MOCK_LOG" ]]
MOCK_CI=pending expect_fail bash "$helper" status
MOCK_CI=failure expect_fail bash "$helper" download "$tmp/out"
MOCK_MISSING=SHA256SUMS expect_fail bash "$helper" status
git remote set-url origin https://github.com/invalid/invalid
expect_fail bash "$helper" status
git remote set-url origin "$url"
bash "$helper" download "$tmp/out"
[[ "$(wc -l < "$MOCK_LOG")" -eq 4 ]]
bash "$helper" verify "$tmp/out"
bash "$helper" review "$tmp/out"
[[ "$(wc -l < "$MOCK_LOG")" -eq 4 ]]
grep -q 'Review README' "$tmp/out/review.txt"
grep -q 'target manifest' "$tmp/out/review.txt"
grep -q 'host manifest' "$tmp/out/review.txt"
bash "$helper" license-review "$tmp/out"
grep -q 'MANUAL REVIEW REQUIRED' "$tmp/out/license-review.txt"
grep -q 'source not found at expected path' "$tmp/out/license-review.txt"
grep -q 'BR2_SHARED_LIBS=y' "$tmp/out/license-review.txt"
grep -qx 'VERSION' "$tmp/out/portable-files.txt"
[[ "$(wc -l < "$MOCK_LOG")" -eq 4 ]]
printf 'corrupt\n' >> "$tmp/out/$portable"
expect_fail bash "$helper" verify "$tmp/out"
expect_fail bash "$helper" download "$tmp/out"
[[ "$(wc -l < "$MOCK_LOG")" -eq 4 ]]
rm "$tmp/out/$portable"
bash "$helper" download "$tmp/out"
[[ "$(wc -l < "$MOCK_LOG")" -eq 5 ]]
# GitHub digest が一致しても manifest が別の path を指す場合は拒否する。
printf '%064d  ../../unexpected\n' 0 > "$MOCK_ASSETS/SHA256SUMS"
cp "$MOCK_ASSETS/SHA256SUMS" "$tmp/out/SHA256SUMS"
expect_fail bash "$helper" verify "$tmp/out"
printf 'Release review helper tests passed.\n'
