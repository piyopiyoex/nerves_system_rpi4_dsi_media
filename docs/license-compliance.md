# 配布前のライセンス・対応ソース確認

公式 Nerves と同じ構築方法と Buildroot の legal-info を利用する。独自の監査・ダウンロードツールは維持しない。方針は [ADR 0003](adr/0003-keep-release-tooling-simple.md) を参照する。

## 確認手順

保守ブランチで対象 VERSION を確認して実行する。

```sh
just release-status
just release-review
```

既存 asset の保存先があれば `just release-review /path/to/downloads` を使用する。GitHub の SHA-256 と CI の checksum を検証し、既存 archive を上書きせず、review.txt に Buildroot の README、manifest.csv、host-manifest.csv とメディア関連設定をまとめる。実設定の全体は次のように確認できる。

```sh
tar -xOzf buildroot-legal-info.tar.gz ./buildroot.config
tar -tzf buildroot-legal-info.tar.gz
```

上記 tar コマンドは取得済み asset の保存先で実行する。legal-info は確認資料であり、ライセンス適合の証明ではない。

## 公開前チェック

- [ ] タグ、CI、portable archive と checksum が一致する。
- [ ] legal-info の WARNING と manifest を確認する。元タグの設定・patch・build script、対応ソースとライセンス通知を揃える。
- [ ] 上流由来の不足資料（Buildroot 本体、外部 toolchain、localedef 等）は固定版の公式資料を利用し、配布するバイナリとの対応関係・入手方法を確認する。Hex toolchain wrapper だけでは compiler の対応ソースにならない。上流の公開や URL の存在だけを根拠に承認しない。
- [ ] 独自追加の FFmpeg、GStreamer、関連 plugin、libdrm 等とその依存関係を重点的に確認する。FFmpeg の実バイナリの buildconf、linkage、GPL / nonfree 設定、ライセンス表示、LGPL 等の条件を確認する。特許等は別の論点として扱う。
- [ ] firmware・binary と、配布する source archive 全体の再配布条件を確認する。条件を満たせない内容は公開しない。
- [ ] 必要な対応ソースと通知を同じ release または適切な継続的配布先で提供する。配布先・対象版・確認根拠を記録する。必要なら追加 asset を作り checksum を付ける。GitHub の asset サイズ制限も確認する。
- [ ] [構築とリリース](system-release.md) の実機確認・公開後の取得確認を行う。公開前の確認結果を記録して maintainer が手動公開する。

未解決の再配布条件や対応ソース不足があれば draft のままにする。判断が難しい場合は上流への問い合わせや専門家への相談を行う。

## 初回 release の既存資料

以前の補助ツールで取得した source-preparation、buildroot-source-preparation、license-review.txt は調査資料として保持する。再収集・削除は不要。Buildroot 2026.05 の archive、署名、COPYING と固定 Nerves package は取得済みだが、署名の信頼性や元 CI との対応は未確認。toolchain の独自収集は採用しない。既存レポートは公開承認ではない。検証結果と残課題は [作業記録](worklog/2026-12-13-release-review.md) を参照する。

## 参考

- [Buildroot manual: legal-info](https://buildroot.org/downloads/manual/manual.html#legal-info)
- [Nerves System BR](https://github.com/nerves-project/nerves_system_br)
- [Nerves toolchains](https://github.com/nerves-project/toolchains)
- [Nerves の CI と source mirror](https://github.com/gridpoint-com/actions-nerves-system)
- [FFmpeg legal](https://ffmpeg.org/legal.html)
