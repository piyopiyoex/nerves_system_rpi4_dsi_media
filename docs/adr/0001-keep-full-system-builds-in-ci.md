# ADR 0001: CI のフルビルドを維持し、上流 Nerves に準じたキャッシュを活用する

- 日付: 2026-12-12
- 状態: 採用（キャッシュの効果は CI で検証する）

## 背景

Nerves システムの構築では Buildroot によって Linux カーネルやユーザーランドなどを構築する。標準の GitHub-hosted Ubuntu runner でのキャッシュ未使用の CI はおおむね 50～75 分を要する（[初回の検証記録](../worklog/2026-12-12-system-artifact.md)）。PR、保守ブランチへの push、タグ push で構築する場合、1 回 50 分と仮定すると 1 リポジトリあたり約 150 runner 分、両リポジトリで約 300 runner 分となる。並列実行時の経過時間とは異なる。

公開リポジトリの標準 GitHub-hosted runner は現行の料金体系では無料で利用できるが、実行時間、キャッシュ、artifact の容量などの制約は別途考慮する。

上流の Nerves 1 用共有 action（現在の `gridpoint-com/actions-nerves-system@v1`）はダウンロードキャッシュと Buildroot の ccache を利用する。Nerves 2 用共有 action でも同様の仕組みが採用されている。キャッシュはフルビルドによる検証と両立するため、独自 fork でもこの方針に合わせる。

## 決定

PR、保守ブランチへの push、タグ push のフルビルドを維持する。Buildroot のソース取得とコンパイラの処理をキャッシュで効率化するが、完成済みのシステムや Buildroot の出力ディレクトリはキャッシュしない。

- `~/.nerves/dl`: ダウンロードしたソースやツールチェーンを再利用する。キーには runner 環境とロックファイル・構築設定等のハッシュを含める。部分一致で以前のダウンロードを利用できる。Nerves 2 は生成した archive も同じディレクトリに置くため、独自版の archive ディレクトリを cache 対象外とし、cache key の名前空間を変更する。
- compiler cache: Nerves 1 では `BR2_CCACHE_*`、Nerves 2 では `NERVES_CCACHE_DIR` と `NERVES_CCACHE_INITIAL_SETUP=--max-size=1G` を使う。キーは runner 環境、`mix.lock`、`nerves_defconfig`、commit SHA に基づき、同じ構築条件の以前のキャッシュを復元できるようにする。
- キャッシュは SHA 固定の GitHub Actions cache v6 で復元し、検証が成功した非タグ実行で保存する。PR のキャッシュは GitHub の ref 単位の制約に従う。タグ実行は復元のみ行う。
- キャッシュがない場合もソースから構築する。キャッシュ取得・保存の障害だけでは構築を失敗させない。ccache が有効であることと統計を CI ログで確認する。
- REUSE、ソース検査、システム構築、lint、portable artifact、checksum、legal-info の検証は省略しない。公開対象はタグの実行で生成する。既存の concurrency と Dependabot のグループ更新も維持する。

アプリケーション側では配布済みシステムを利用し、アプリの変更ごとにシステムを再構築しないことを優先する。配布手順は [システムの構築とリリース](../system-release.md) に従う。

## 検討した代替案

| 案 | 判断 |
| --- | --- |
| キャッシュなしのフルビルド | キャッシュ障害時のフォールバックとして維持する |
| 文書変更時にフルビルドを省略 | 保留。必須チェックとリリース前検証との整合性が必要 |
| マージ後 artifact の再利用 | 保留。対象 commit、構築条件、由来、checksum、legal-info の一致を保証する必要がある |
| Blacksmith、AWS S3 ミラー、専用 runner | 当面不要。標準 runner と GitHub のキャッシュで運用を簡素に保つ |

## 結果とトレードオフ

キャッシュヒットによる短縮を期待するが、実測値はまだない。キャッシュの転送時間や保存容量、無効化、eviction を考慮する。フルビルド成功はビット単位の再現性、実機動作、ライセンス適合を単独で保証しない。

## 検証と見直し条件

キャッシュがない CI と、同じ構築条件でキャッシュがある CI を比較し、ビルド時間、全体の実行時間、ccache の hit/miss、キャッシュ容量、artifact と legal-info の生成結果を記録する。改善が見られない場合は容量やキーを見直す。Nerves 2 では `NERVES_CCACHE_DIR` を使い、Buildroot 出力ディレクトリはキャッシュしない。

## 参考

- [Nerves 1 build action](https://github.com/gridpoint-com/actions-nerves-system/blob/v1/build-system/action.yml)
- [Nerves 1 download cache](https://github.com/gridpoint-com/actions-nerves-system/blob/v1/.internal/restore-nerves-downloads/action.yml)
- [Nerves 2 build action](https://github.com/nerves-project/actions-nerves2-package/blob/v0/build-package/action.yml)
- [GitHub Actions dependency caching](https://docs.github.com/en/actions/using-workflows/caching-dependencies-to-speed-up-workflows)
