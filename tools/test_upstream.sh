#!/usr/bin/env bash
# SPDX-FileCopyrightText: None
# SPDX-License-Identifier: CC0-1.0
set -euo pipefail
helper="$(pwd)/tools/upstream.sh"
tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT
export GIT_CONFIG_NOSYSTEM=1 GIT_CONFIG_GLOBAL=/dev/null
export GIT_AUTHOR_NAME=Test GIT_AUTHOR_EMAIL=test@example.invalid
export GIT_COMMITTER_NAME=Test GIT_COMMITTER_EMAIL=test@example.invalid
export GIT_TERMINAL_PROMPT=0
export GIT_EDITOR=true
mkdir "$tmp/bin"
cat > "$tmp/bin/gh" <<'MOCK'
#!/usr/bin/env bash
case "$2" in
    */releases/latest) printf 'v2.2.5\n' ;;
    */releases/tags/*) printf '%s\n' "${MOCK_STABLE:-true}" ;;
    *) exit 1 ;;
esac
MOCK
chmod +x "$tmp/bin/gh"
export PATH="$tmp/bin:$PATH"
git init -q -b main "$tmp/up"
cd "$tmp/up"
printf '2.1.0\n' > VERSION
printf 'base\n' > settings
git add .
git commit -qm base
git tag -a v2.1.0 -m base
printf 'upstream update\n' > settings
git commit -qam update
git tag -a v2.2.5 -m update
git init -q --bare "$tmp/origin"
git clone -q --branch v2.1.0 "$tmp/up" "$tmp/work"
cd "$tmp/work"
git switch -qc v2.1
git remote remove origin
git remote add origin https://github.com/piyopiyoex/nerves_system_rpi3_dsi_media.git
git config "url.$tmp/origin.insteadOf" https://github.com/piyopiyoex/nerves_system_rpi3_dsi_media.git
git config "url.$tmp/up.insteadOf" https://github.com/nerves-project/nerves_system_rpi3.git
printf '2.1.0-dsi-media.0\n' > VERSION
printf '  @app :nerves_system_rpi3\n' > mix.exs
printf 'custom\n' > settings
git add .
git commit -qm custom
git push -q -u origin v2.1
head=$(git rev-parse HEAD)
expect_fail() { if "$@" >"$tmp/out" 2>&1; then echo "Expected failure: $*" >&2; exit 1; fi; }
bash "$helper" setup
bash "$helper" setup
bash "$helper" check | grep -F 'v2.2.5'
bash "$helper" diff v2.2.5 >"$tmp/diff"
grep -F 'upstream update' "$tmp/diff"
[[ "$(git rev-parse HEAD)" == "$head" && -z "$(git status --porcelain)" ]]
bash "$helper" audit >"$tmp/audit"
grep -F 'custom' "$tmp/audit"
expect_fail bash "$helper" update v2.1.0
expect_fail bash "$helper" update v2.2.5-rc.1
printf dirty > dirty
expect_fail bash "$helper" update v2.2.5
rm dirty
MOCK_STABLE=false expect_fail bash "$helper" update v2.2.5
git remote set-url upstream https://github.com/invalid/invalid
expect_fail bash "$helper" check
git remote set-url upstream https://github.com/nerves-project/nerves_system_rpi3.git
git commit --allow-empty -qm ahead
expect_fail bash "$helper" update v2.2.5
git reset -q --hard "$head"
# 競合は残し、元の保守ブランチもリモートも更新しない。
expect_fail bash "$helper" update v2.2.5
[[ "$(git branch --show-current)" == update-upstream-v2.2.5 ]]
[[ -n "$(git ls-files -u)" ]]
[[ "$(git rev-parse v2.1)" == "$head" && "$(git rev-parse v2.2)" == "$head" ]]
[[ -z "$(git ls-remote origin refs/heads/v2.2 refs/heads/update-upstream-v2.2.5)" ]]
git merge --abort
git switch -q v2.1
git branch -D update-upstream-v2.2.5 >/dev/null
# 競合を解決して merge commit の祖先関係を保存する。
expect_fail bash "$helper" update v2.2.5
printf 'custom plus upstream update\n' > settings
printf '2.2.5-dsi-media.0\n' > VERSION
git add settings VERSION
git commit -qm 'Merge upstream v2.2.5'
git merge-base --is-ancestor refs/tags/upstream/v2.2.5 HEAD
[[ "$(git rev-list --parents -n 1 HEAD | wc -w)" -eq 3 ]]
bash "$helper" audit >"$tmp/audit"
grep -F 'custom plus upstream update' "$tmp/audit"
[[ "$(git rev-parse v2.1)" == "$head" ]]
# 同じ minor 内の更新では新しい保守ブランチを作らない。
git switch -q v2.2
git merge -q --ff-only update-upstream-v2.2.5
git push -q -u origin v2.2
git -C "$tmp/up" commit --allow-empty -qm patch
git -C "$tmp/up" tag v2.2.6
bash "$helper" update v2.2.6
[[ "$(git branch --show-current)" == update-upstream-v2.2.6 ]]
git rev-parse --verify MERGE_HEAD >/dev/null
git merge --abort
printf 'Upstream helper tests passed.\n'
