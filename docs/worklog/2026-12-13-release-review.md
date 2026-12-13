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
