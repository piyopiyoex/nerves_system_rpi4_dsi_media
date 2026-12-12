# portable system artifact 配布基盤

## 設計

上流 v2.1.0 の構築・配布方式に合わせ、fork の GitHub Releases を artifact site に設定した。Mix app 名と VERSION、lockfile、Buildroot、カーネル、DSI/media の構成を維持する。共有 action の repository 名と Mix app 名が一致する前提を避けるため、標準 Mix task を使用する。

AWS、Blacksmith、Hex publish は導入しない。版は上流版に `-dsi-media.N` を付け、対応するタグから draft GitHub Release を作成する。公開前に対応ソース、ライセンス、実機検証結果を確認する。

Pi 3 / Pi 4 で justfile と CI を共通化した。軽量な check と build / lint / artifact を分離し、生成物の上書きや古い legal-info の取り違えを防ぐ。Markdown 文書の REUSE 設定は `docs/**/*.md` で管理する。

## 初回 CI 検証

- 対象 commit: `065acc0`
- [システム CI](https://github.com/piyopiyoex/nerves_system_rpi4_dsi_media/actions/runs/48877649350): 成功、約 55 分
- [REUSE](https://github.com/piyopiyoex/nerves_system_rpi4_dsi_media/actions/runs/48877649290): 成功
- Portable archive: 348 MiB
- legal-info の Actions artifact: 1.21 GB
- runner 終了時の空き容量: 86 GiB

初回の REUSE エラー（既存文書の metadata 不足）と mix.exs の整形エラーを修正した。system lint の未使用変数警告と setup-just の間接依存 action の Node.js 非推奨警告は残るが、検査は成功した。

上記は整理前の検証記録。最終 commit の CI は改めて確認する。タグ専用 job、公開 artifact の自動取得、対応ソースの内容レビュー、実機動作は未検証。既存文書への CC-BY-4.0 適用は寄稿者の確認を前提とする。

## リリース補助

AtomLGFX の開発コマンドに合わせ、VERSION を基準に release-notes / release-check / release-github を追加した。タグの push と draft Release の生成を分離し、既存のタグ・Release を上書きしない。リリースノートの生成は CI と共通化した。一時 Git repository と gh のモックを用いた検査を check-source に追加した。
