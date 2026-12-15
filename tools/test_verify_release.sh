#!/usr/bin/env bash
# SPDX-FileCopyrightText: None
# SPDX-License-Identifier: CC0-1.0
set -euo pipefail
helper="$(pwd)/tools/verify_release.sh"
tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT
export GIT_CONFIG_NOSYSTEM=1 GIT_CONFIG_GLOBAL=/dev/null
export GIT_AUTHOR_NAME=Test GIT_AUTHOR_EMAIL=test@example.invalid
export GIT_COMMITTER_NAME=Test GIT_COMMITTER_EMAIL=test@example.invalid
mkdir "$tmp/bin" "$tmp/assets"
export ASSETS="$tmp/assets"
cat > "$tmp/bin/gh" <<'MOCK'
#!/usr/bin/env bash
case "$2" in
    view) printf '%s\n' "${MOCK_PUBLISHED:-true}" ;;
    download)
        while [[ $# -gt 0 ]]; do
            if [[ "$1" == --dir ]]; then
                [[ "$2" == "$PWD"/deploy/.verify-release.* ]] || exit 1
                cp "$ASSETS"/* "$2"; exit
            fi
            shift
        done
        exit 1 ;;
    *) exit 1 ;;
esac
MOCK
chmod +x "$tmp/bin/gh"
export PATH="$tmp/bin:$PATH"
git init -q -b v2.1 "$tmp/work"
cd "$tmp/work"
printf '/deploy/\n' > .gitignore
printf '2.1.0-dsi-media.0\n' > VERSION
printf '  @app :nerves_system_rpi4\n' > mix.exs
git add .
git commit -qm initial
git tag -a v2.1.0-dsi-media.0 -m test
git config "url.$tmp/work.insteadOf" https://github.com/piyopiyoex/nerves_system_rpi4_dsi_media.git
name=nerves_system_rpi4-portable-2.1.0-dsi-media.0-TEST.tar.gz
tar -czf "$ASSETS/$name" VERSION
(cd "$ASSETS" && sha256sum "$name" > SHA256SUMS)
bash "$helper"
[[ -z "$(find deploy -mindepth 1 -print -quit)" ]]
expect_fail() { if "$@" >"$tmp/out" 2>&1; then echo "Expected failure: $*" >&2; exit 1; fi; }
MOCK_PUBLISHED=false expect_fail bash "$helper"
printf dirty > dirty
expect_fail bash "$helper"
rm dirty
printf corrupt >> "$ASSETS/$name"
expect_fail bash "$helper"
(cd "$ASSETS" && sha256sum "$name" > SHA256SUMS)
sed -i 's@  .*@  ../outside@' "$ASSETS/SHA256SUMS"
expect_fail bash "$helper"
printf 'Release verification tests passed.\n'
