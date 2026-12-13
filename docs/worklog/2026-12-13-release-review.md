# 初回 draft Release のライセンス調査

2026-12-13（JST）。対象は両機種の v2.1.0-dsi-media.0。実際の draft asset を開発者の Linux 環境で取得・検証した。全 4 asset の GitHub SHA-256 と 2 manifest が一致し、review.txt が生成された。

| 対象 | release commit |
| --- | --- |
| Pi 3 | 1aa1fdfe4aecd3070cc25d14b3ab5ea3fb8cbd48 |
| Pi 4 | 034e5dd20c027cc1861f400023432b3ebbbb7b9e |

両機種で Linux、BusyBox、FFmpeg、localedef のソース archive を確認した。Pi 4 は Mesa3D のソース・patch も確認した。FFmpeg 6.1.5 は BR2_SHARED_LIBS=y、GPL / NONFREE 無効、EXTRACONF 空。実バイナリの確認は未実施。

Buildroot の WARNING は両機種とも Buildroot 本体未保存、external toolchain license 未保存、localedef license 未保存。localedef の glibc archive と patch は存在する。firmware archive と toolchain バイナリも存在するが、再配布条件・対応ソースの完全性は未確認。

元の mix.lock と上流スクリプトから Nerves 1.14.3、nerves_system_br 1.34.0、Buildroot 2026.05、toolchain 15.3.0 を特定した。[Buildroot version](https://github.com/nerves-project/nerves_system_br/blob/v1.34.0/create-build.sh)、[toolchain versions](https://github.com/nerves-project/toolchains/blob/v15.3.0/configs/toolchain_versions.exs) を参照。ツールチェーンの glibc 2.43 と host localedef の glibc revision は区別する。

公開判断は未完了。元の release tag と archive は変更しない。実際の配布用対応ソース、firmware の条件、実機・公開後取得確認は別途実施する。[確認手順](../license-compliance.md) を追加する。

## 実 asset を使った補助ツールの検証

両機種で Elixir 版の release-license-review と release-source-prepare が正常終了し、元タグの source archive と lock checksum 照合済み Hex package を取得した。報告書では同じ source が Pi 3 の target 側、Pi 4 の host 側で不足候補になった。[Buildroot 2026.05 の収集処理](https://github.com/buildroot/buildroot/blob/2026.05/package/pkg-generic.mk#L1168-L1183) は hardlink-or-copy を使用する。従来の判定が hard link を除外していたため、archive 内で一意な通常ファイルに解決できる hard link を認識するよう修正した。実 archive の link 表記と修正後の結果は要再確認。source の完全性・再配布条件・公開承認は未完了。

## Buildroot 本体の補完方針

元タグの nerves_system_br 1.34.0 が Buildroot 2026.05 を指定し、Nerves の patch と構築 script を同じ Hex package に含むことを上流実装から確認した。公式配布 archive と detached signature を別ディレクトリに収集する。既存資料・cache は照合し、署名認証は信頼できる鍵または独立した digest が得られるまで未完了とする。実 asset での追加収集と署名確認は未実施。

## 上流準拠への方針変更

両機種の実 asset で #8 の hard link 修正と #9 の Buildroot 追加収集・再実行に成功した。Buildroot archive SHA-256 は両機種とも 5b466496a849716da3b23565425dded19656a998a83c7239b30e06fa3d56e19f で、ローカル cache と一致した。署名認証は未完了。#10 の toolchain 調査では実 binary 設定と wrapper の Bison version metadata に不一致があり停止した。

公式 Nerves v2.1.0 は source / all / legal-info と GitHub Release を使用し、共有 CI action で source mirror を維持している。本 fork は独自の toolchain を開発しないため、自前の監査・収集機能を維持しない方針へ変更した。#10 は採用せず、#8・#9 の独自補助ツールは削除する。既存の資料、タグ、asset、Git 履歴は保持し、標準 legal-info と手動の配布前チェックを利用する。公開判断と未解決事項は継続する。
