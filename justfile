# SPDX-FileCopyrightText: None
# SPDX-License-Identifier: CC0-1.0

set shell := ["bash", "-eu", "-o", "pipefail", "-c"]
set positional-arguments

system_app := `sed -n 's/^  @app :\([a-z0-9_]*\)$/\1/p' mix.exs`
bootstrap_version := "1.17.4"

# 開発コマンドを一覧表示する。
@default:
    just --list

# システム名・版とローカル環境を確認する。
@info:
    printf "System: %s\nVersion: %s\n" "{{system_app}}" "$(cat VERSION)"
    printf "Nerves bootstrap (setup): %s\n" "{{bootstrap_version}}"
    just --version
    if command -v elixir >/dev/null; then elixir --version; else echo "Elixir: not installed"; fi
    if command -v fwup >/dev/null; then fwup --version; else echo "fwup: not installed"; fi
    if command -v reuse >/dev/null; then reuse --version; else echo "REUSE: not installed"; fi
    df -h .

# Hex・Rebar が導入済みの環境で bootstrap と固定依存を取得する。
@setup:
    env -u MIX_TARGET MIX_ENV=dev mix archive.install hex nerves_bootstrap "{{bootstrap_version}}" --force
    env -u MIX_TARGET MIX_ENV=dev mix deps.get --check-locked

# Elixir コードを整形する。
@format:
    env -u MIX_TARGET MIX_ENV=dev mix format

# 軽量検査。Buildroot の構築や公開は行わない。
@check: check-source check-license
    git diff --check
    git diff --cached --check

# ソースと Hex パッケージを検査する。
@check-source: check-format check-package check-release check-upstream

@check-format:
    env -u MIX_TARGET MIX_ENV=dev mix format --check-formatted

@check-license:
    reuse lint --plain

# 一時ディレクトリでソースパッケージを検証する（Hex へは公開しない）。
@check-package:
    dir=$(mktemp -d); trap 'rm -rf "$dir"' EXIT; env -u MIX_TARGET MIX_ENV=dev mix hex.build --unpack --output "$dir/package"

# Nerves 2 の artifact build task でシステムをソースから構築する。
@build:
    env -u MIX_TARGET MIX_ENV=dev mix nerves.artifact.build

# Buildroot の defconfig を検査する。
@lint:
    env -u MIX_TARGET MIX_ENV=dev mix nerves.system.lint nerves_defconfig

# portable archive と SHA256SUMS を空の出力先に生成する。
@artifact out="deploy/system":
    #!/usr/bin/env bash
    set -euo pipefail
    mkdir -p "$1"
    out=$(cd "$1" && pwd)
    if [[ -n "$(find "$out" -mindepth 1 -maxdepth 1 -print -quit)" ]]; then
      echo "Artifact output directory must be empty: $out" >&2
      exit 1
    fi
    test -n "{{system_app}}"
    archive=$(env -u MIX_TARGET MIX_ENV=dev mix eval 'package = Nerves.BuildPlan.find_package(Nerves.build_plan(), :{{system_app}}); [download] = package.downloads; IO.puts("ARCHIVE_PATH=" <> download.archive_path)' | sed -n 's/^ARCHIVE_PATH=//p')
    if [[ ! -s "$archive" ]]; then
      printf 'System archive not found: %s\n' "$archive" >&2
      exit 1
    fi
    tar -tzf "$archive" >/dev/null
    cp "$archive" "$out/"
    (cd "$out" && sha256sum -- "$(basename "$archive")" > SHA256SUMS)
    ls -lh "$out"

# Buildroot legal-info を対応ソースのレビュー用に保存する。
@legal-info out="deploy/legal-info":
    #!/usr/bin/env bash
    set -euo pipefail
    build_root=$(env -u MIX_TARGET MIX_ENV=dev mix eval 'IO.puts("BUILD_ROOT=" <> Mix.Project.build_path())' | sed -n 's/^BUILD_ROOT=//p')
    if [[ ! -d "$build_root" ]]; then
      printf 'Nerves build directory not found: %s\n' "$build_root" >&2
      exit 1
    fi
    legal_dir="$build_root/nerves/{{system_app}}/build/legal-info"
    if [[ ! -s "$legal_dir/manifest.csv" ]]; then
      echo "Buildroot legal-info not found for the current system: $legal_dir" >&2
      exit 1
    fi
    mkdir -p "$1"
    out=$(cd "$1" && pwd)
    if [[ -n "$(find "$out" -mindepth 1 -maxdepth 1 -print -quit)" ]]; then
      echo "Legal-info output directory must be empty: $out" >&2
      exit 1
    fi
    tar -C "$legal_dir" -cf - . | gzip -1 > "$out/buildroot-legal-info.tar.gz"
    (cd "$out" && sha256sum -- buildroot-legal-info.tar.gz > SHA256SUMS)

# Buildroot の開発シェルに入る。
@shell:
    env -u MIX_TARGET MIX_ENV=dev mix nerves.artifact.shell "{{system_app}}"

# このシステムの構築成果物を削除する（再構築が必要）。
@clean:
    env -u MIX_TARGET MIX_ENV=dev mix nerves.artifact.clean "{{system_app}}"

# リリース補助の構文と動作を検証する（実際のタグや Release は作成しない）。
@check-release:
    bash -n tools/release_github.sh
    bash -n tools/test_release_github.sh
    bash tools/test_release_github.sh
    bash -n tools/review_release.sh
    bash -n tools/test_review_release.sh
    bash tools/test_review_release.sh

# VERSION に対応する CHANGELOG の内容を表示する。
@release-notes:
    bash tools/release_github.sh notes

# タグ作成前の状態を検査する（公開しない）。
@release-check:
    bash tools/release_github.sh check

# 確認後にタグを push し、CI による draft Release 作成を開始する。
@release-github:
    bash tools/release_github.sh tag

# タグ CI と Release の状態・asset を確認する（読み取り専用）。
@release-status:
    bash tools/review_release.sh status

# Release asset を取得し、checksum を確認する。既存ファイルは上書きしない。
@release-download out="":
    bash tools/review_release.sh download "$1"

# 取得済み asset の checksum を確認する。
@release-verify out="":
    bash tools/review_release.sh verify "$1"

# asset を取得・検証し、対応ソース確認用のレポートを作る（公開しない）。
@release-review out="":
    bash tools/review_release.sh review "$1"

# merge 設定を確認し、upstream と GitHub CLI の既定を設定する（既存 URL は上書きしない）。
[group('upstream')]
@upstream-setup:
    bash tools/upstream.sh setup

# GitHub で merge commit のみ許可されていることを確認する（読み取り専用）。
[group('upstream')]
@upstream-check-merge-policy:
    bash tools/upstream.sh check-merge-policy

# 対象 fork の merge 設定を変更し、merge commit のみ許可する（管理権限が必要）。
[group('upstream')]
@upstream-enforce-merge-policy:
    bash tools/upstream.sh enforce-merge-policy

# GitHub の最新安定版を確認する（作業ツリーは変更しない）。
[group('upstream')]
@upstream-check:
    bash tools/upstream.sh check

# 現在の上流ベースと指定タグの commit・差分を表示する。
[group('upstream')]
@upstream-diff tag:
    bash tools/upstream.sh diff "$1"

# 更新用ブランチを作り、正確な上流タグを未コミットで merge する。
[group('upstream')]
@upstream-update tag:
    bash tools/upstream.sh update "$1"

# 上流タグからの独自差分を確認する（既定は VERSION のベース）。
[group('upstream')]
@upstream-audit tag="":
    if [[ -n "$1" ]]; then bash tools/upstream.sh audit "$1"; else bash tools/upstream.sh audit; fi

# 上流更新・公開 artifact 検証のテスト（一時 repository と gh mock）。
@check-upstream:
    bash -n tools/upstream.sh
    bash -n tools/test_upstream.sh
    bash -n tools/verify_release.sh
    bash -n tools/test_verify_release.sh
    bash tools/test_upstream.sh
    bash tools/test_verify_release.sh

# 公開タグの commit で portable artifact を取得し checksum を検証する。
@release-verify-published:
    bash tools/verify_release.sh

