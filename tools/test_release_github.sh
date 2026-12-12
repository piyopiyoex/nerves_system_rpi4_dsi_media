#!/usr/bin/env bash
# SPDX-FileCopyrightText: None
# SPDX-License-Identifier: CC0-1.0

set -euo pipefail
helper="$(pwd)/tools/release_github.sh"
tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT
export GIT_CONFIG_NOSYSTEM=1 GIT_CONFIG_GLOBAL=/dev/null
export GIT_AUTHOR_NAME=Test GIT_AUTHOR_EMAIL=test@example.invalid
export GIT_COMMITTER_NAME=Test GIT_COMMITTER_EMAIL=test@example.invalid
export GIT_TERMINAL_PROMPT=0
mkdir "$tmp/bin"
cat > "$tmp/bin/gh" <<'MOCK'
#!/usr/bin/env bash
case "$1" in
    auth) exit 0 ;;
    api)
        [[ "${MOCK_API_FAIL:-0}" == 0 ]] || exit 1
        case "$*" in
            */actions/workflows/ci.yml/runs\?*)
                printf '%s\n' "${MOCK_CI:-success}"
                ;;
            */releases\?*) printf '%s\n' "${MOCK_RELEASE:-}" ;;
            *) exit 1 ;;
        esac
        ;;
    *) exit 1 ;;
esac
MOCK
chmod +x "$tmp/bin/gh"
export PATH="$tmp/bin:$PATH"
git init -q --bare "$tmp/remote.git"
git init -q -b v2.1 "$tmp/work"
cd "$tmp/work"
repo=piyopiyoex/nerves_system_rpi3_dsi_media
url="https://github.com/$repo"
git config "url.$tmp/remote.git.insteadOf" "$url"
git remote add origin "$url"
printf '2.1.0-dsi-media.0\n' > VERSION
printf '  @github_repository "%s"\n' "$repo" > mix.exs
printf '# Changelog\n\n## v2.1.0-dsi-media.0\n\n* Current notes\n\n## v2.1.0\n\n* Old notes\n' > CHANGELOG.md
git add .
git commit -qm initial
git push -q -u origin v2.1
tag=v2.1.0-dsi-media.0
expect_fail() {
    if "$@" >"$tmp/stdout" 2>"$tmp/stderr"; then
        printf 'Expected failure: %s\n' "$*" >&2
        exit 1
    fi
}
assert_no_tag() {
    if git show-ref --verify --quiet "refs/tags/$tag"; then
        exit 1
    fi
    [[ -z "$(git ls-remote origin "refs/tags/$tag")" ]]
}
notes=$(bash "$helper" notes)
[[ "$notes" == *"Current notes"* && "$notes" != *"Old notes"* ]]
bash "$helper" check
assert_no_tag
printf 'dirty\n' > dirty
expect_fail bash "$helper" check
rm dirty
git switch -qc other
expect_fail bash "$helper" check
git switch -q v2.1
printf 'invalid\n' > VERSION
expect_fail bash "$helper" notes
git restore VERSION
printf '# Changelog\n' > CHANGELOG.md
expect_fail bash "$helper" notes
git restore CHANGELOG.md
MOCK_API_FAIL=1 expect_fail bash "$helper" check
MOCK_RELEASE="$tag" expect_fail bash "$helper" check
MOCK_CI=pending expect_fail bash "$helper" check
MOCK_CI=failure expect_fail bash "$helper" check
assert_no_tag
expect_fail bash -c 'printf "n\n" | bash "$1" tag' _ "$helper"
assert_no_tag
git tag "$tag"
expect_fail bash "$helper" check
git tag -d "$tag" >/dev/null
git remote set-url origin https://github.com/invalid/invalid
expect_fail bash "$helper" check
git remote set-url origin "$url"
printf 'y\n' | bash "$helper" tag
[[ "$(git cat-file -t "refs/tags/$tag")" == tag ]]
[[ "$(git rev-list -n 1 "$tag")" == "$(git rev-parse HEAD)" ]]
[[ -n "$(git ls-remote origin "refs/tags/$tag")" ]]
expect_fail bash "$helper" check
expect_fail bash "$helper" tag
# 新しい保守ブランチは VERSION から解決する。
git switch -qc v2.2
printf '2.2.5-dsi-media.0\n' > VERSION
printf '\n## v2.2.5-dsi-media.0\n\n* Update\n' >> CHANGELOG.md
git add VERSION CHANGELOG.md
git commit -qm update
git push -q -u origin v2.2
bash "$helper" check
printf 'Release helper tests passed.\n'
