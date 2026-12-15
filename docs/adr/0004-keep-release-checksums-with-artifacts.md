# ADR 0004: 配布する archive と同じ実行で checksum を生成する

- 日付: 2026-12-14
- 状態: 採用（CI と利用側での検証は未実施）

## 背景

Nerves 2 は `artifact_checksum: true` により、source package の `checksum.exs` を使って archive の SHA-256 を検証できる。公式システムは CI で archive を作り、その checksum を Hex の source package に含める。GitHub Releases に置いた manifest を自動取得して検証する機能ではない。

本 fork は Git tag を source dependency とし、タグ push の CI で配布用 archive を構築する。source fingerprint が同じでも、独立した Buildroot build の tarball がバイト単位で一致する保証はない。

## 決定

- Nerves 標準の artifact site、archive 名、source fingerprint、resolver を維持する。
- `artifact_checksum: true` は設定せず、`checksum.exs` を Git に含めない。
- タグ CI の archive と、その実行で生成した SHA256SUMS を draft Release に保存する。従来の GitHub asset digest と checksum 検証を維持する。
- `mix.exs` の `build_runner_opts` で `source all legal-info` を指定し、同じ Buildroot build から対応ソースの確認資料を生成する。Pi 4 では追加の `Config.in` / `external.mk` を使わない。

## 代替案と結果

公式の source-side checksum 検証を有効にするには、事前構築した archive と manifest を固定し、後から付与した Git tag に同じ bytes を配布する仕組みが必要となる。独立したビルドの再現性や長期 artifact 保管に依存する新しい release 手順は今回導入しない。Hex への公開も行わない。

利用側の Nerves 2 による source-side SHA-256 の自動検証は利用できない。配布者による checksum 確認と利用者の手動検証は維持する。将来、同一 archive の配布を標準的な仕組みで簡潔に保証できる場合は見直す。

## 参考

- [Nerves 2.0.0-pre.9 checksum validation](https://github.com/nerves-project/nerves/blob/v2.0.0-pre.9/lib/nerves/artifact_resolver.ex)
- [Nerves 2 container build](https://github.com/nerves-project/nerves/blob/v2.0.0-pre.9/priv/artifact/nerves-artifact)
- [nerves_system_br 1.35.5 system target](https://github.com/nerves-project/nerves_system_br/blob/v1.35.5/external.mk)
- [nerves_system_br archive creation](https://github.com/nerves-project/nerves_system_br/blob/v1.35.5/scripts/mksystem.sh)
