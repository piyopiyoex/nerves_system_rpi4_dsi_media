# システムの構築とリリース

## 方針

Nerves 公式システムと同じ `artifact_sites: [{:github_releases, "..."}]`、`mix nerves.artifact`、`VERSION` と同じ名前のタグ、GitHub Releases を利用する。Mix package 名 `nerves_system_rpi4` は変更しない。独自の版は上流の版に `-dsi-media.N` を付ける。GitHub Releases はビルド済みシステムの配布にのみ使用し、Hex には公開しない。

| VERSION | Git タグ | 意味 |
| --- | --- | --- |
| `2.1.0-dsi-media.0` | `v2.1.0-dsi-media.0` | 上流 v2.1.0 ベースの初回版 |
| `2.1.0-dsi-media.1` | `v2.1.0-dsi-media.1` | 同じ上流版での独自改訂 |
| `2.1.1-dsi-media.0` | `v2.1.1-dsi-media.0` | 上流 v2.1.1 ベースの初回版 |

Nerves の標準 resolver は `v<VERSION>` を検索する。公開済みの版、タグ、artifact を上書きしない。

上流 v2.1.0 の OTP 29.0.2、Elixir 1.19.5-otp-29、nerves_bootstrap 1.15.0 と既存 lockfile を維持する。AWS / Blacksmith には依存せず Ubuntu 24.04 の GitHub runner を使用する。初回の CI は標準 runner で成功した（[検証記録](worklog/2026-12-12-system-artifact.md)）。上流 Nerves 1 に準じたダウンロードキャッシュと ccache（1 GiB）を利用し、フルビルドによる検証は維持する。専用 runner や AWS は使用しない。方針と検証方法は [ADR 0001](adr/0001-keep-full-system-builds-in-ci.md) を参照する。

## ローカル構築

Linux の [Nerves 開発環境](https://nerves.hexdocs.pm/getting-started.html) と Buildroot の構築依存、上記の BEAM 版、Hex、Rebar、just（CI は 1.59.0）、REUSE（CI は 6.2.0）を準備する。just は system 単体の Mix 実行時にアプリの MIX_TARGET を引き継がない。just は OS パッケージや BEAM のインストーラーではない。

```sh
just info
just setup
just check
just build
just lint
just artifact
just legal-info
```

| コマンド | 用途 |
| --- | --- |
| `just` | コマンド一覧 |
| `just info` | システム名・版、ツール、空き容量 |
| `just setup` | bootstrap と固定依存の取得 |
| `just format` | Elixir コードの整形 |
| `just check` | 整形、Hex ソースパッケージ、REUSE、Git 差分 |
| `just build` | システム構築 |
| `just lint` | defconfig の検査 |
| `just artifact [out]` | portable archive と SHA256SUMS（既定 deploy/system） |
| `just legal-info [out]` | 対応ソースのレビュー資料（既定 deploy/legal-info） |
| `just shell` | Buildroot 開発シェル |
| `just clean` | 対象システムのビルド成果物の削除（次回は再構築） |
| `just check-release` | リリース補助の構文・動作検査（一時 Git repository を使用） |
| `just release-notes` | VERSION に対応するリリースノートの表示 |
| `just release-check` | リリース前の検査（Git、認証、タグ・Release の重複確認） |
| `just release-github` | 確認後にタグを push し draft Release 作成 CI を開始 |
| `just release-status` | 対象タグの CI、Release 状態、asset の確認 |
| `just release-download [out]` | Release asset の取得と checksum 検証 |
| `just release-verify [out]` | 取得済み asset の checksum 検証 |
| `just release-review [out]` | asset の取得・検証と legal-info レポートの作成 |

`just check` は Buildroot の構築を行わない。artifact と legal-info の出力先は空のディレクトリを指定する。`just legal-info` は現在のシステムの build path を参照し、古い構築成果物を流用しない。CI も同じレシピを使用し、公開処理のみ workflow 側に置く。

just を使用しない場合の標準コマンド:

```sh
unset MIX_TARGET
mix archive.install hex nerves_bootstrap 1.15.0 --force
mix deps.get --check-locked
mix compile
mix nerves.system.lint nerves_defconfig
mkdir -p deploy/system
mix nerves.artifact nerves_system_rpi4 --path deploy/system
(cd deploy/system && sha256sum -- *.tar.gz > SHA256SUMS)
```

構築した archive の名前は `nerves_system_rpi4-portable-VERSION-CHECKSUM.tar.gz`。Nerves が決める名前を変更しない。タグ・依存の checksum・ソースと対応する archive の組を保持する。

## CI と公開

1. VERSION の上流 major.minor に対応する保守ブランチ（例: `v2.1`）への PR で CI の source package、Buildroot、lint、portable artifact、legal-info の結果を確認する。
2. release 用 commit を確認してマージし、`VERSION` と `CHANGELOG.md` の版に対応する `v2.1.0-dsi-media.0` のようなタグをその commit に作成する。
3. タグ push の CI は REUSE、タグの保守ブランチへの到達可能性、構築、checksum を検証して portable archive、SHA256SUMS、Buildroot legal-info と legal-info.SHA256SUMS を含む draft GitHub Release を作成する。自動公開しない。タグはマージ済みの対象 commit に付与する。
4. draft に保存された Buildroot の legal-info（CI artifact の保持期間は 14 日間）を確認し、manifest、ライセンス、対応ソースの収録漏れ・警告、パッチとビルド手順を確認する。必要な対応ソース・ライセンスを同じ release または継続的に取得できる適切な配布先に置く。Buildroot が生成する情報だけで十分とは限らない。各 asset が 2 GiB 未満でない場合は CI が停止する。検証可能な別の配布方法を用意し、公開前に対応ソースの配布条件を満たす。draft の legal-info には再配布できない内容が含まれる可能性があるため、必要に応じて公開前に除外・代替する。レビューが完了するまでは公開しない。
5. archive を実際のアプリの新規キャッシュで取得・構築し、実機起動、DSI/media の対象機能、必要に応じ OTA を確認する。draft の archive をテストする場合はローカル展開して `NERVES_SYSTEM` の参照先を設定するか、Nerves の artifact cache に正しい名前で配置する。
6. 実機と対応ソースのレビューを記録し、maintainer が draft を手動公開する。公開後、新規の環境で自動取得を確認する。

タグ作成には GitHub CLI（`gh auth login` 済み）を準備し、マージ済みの保守ブランチ（VERSION から自動判定。例: `v2.1`）で、ブランチ push の CI 成功後に次を実行する。

```sh
git switch v2.1
git pull --ff-only
just release-notes
just release-check
just release-github
```

VERSION と CHANGELOG、対象 origin、clean な作業ツリー、リモートのブランチ先端、既存のタグ・Release、対象 commit の保守ブランチ push CI の成功を検査する。タグの push には確認が必要で、既存のリモートタグは上書きしない。タグ作成後に push が失敗した場合は、同じ commit を指す注釈付きローカルタグで再試行できる。push 済みの場合は Actions の実行を確認し、必要なら失敗した run を再実行する。途中まで作成された draft が存在する場合は asset と checksum を確認して手動で復旧する（公開済みの asset を上書きしない）。GitHub Release の公開は CI とレビュー後に手動で行う。Hex への公開は不要。

## draft Release のレビュー

詳細なライセンス確認・補足ソースの準備は [ライセンス・対応ソース確認](license-compliance.md) に従う。`just release-license-review [out]` と `just release-source-prepare [out]` は公開を行わず、人による確認資料を作成する。

タグ CI の成功後に次を実行する。GitHub CLI の認証が必要で、タグや Release の変更は行わない。

```sh
just release-status
just release-review
```

既定の保存先は Git 管理外の `deploy/release-review/v<VERSION>/`。既に取得済みの asset があれば `just release-review /path/to/downloads` のように指定できる。既存ファイルは上書きせず、GitHub の asset digest と CI が生成した checksum manifest を確認する。不一致の場合は停止するため、原因を確認してから該当ファイルを手動で削除・再取得する。

`review.txt` に Buildroot の README、manifest.csv、host-manifest.csv をまとめる。必要に応じて archive 内のライセンス、ソース、パッチを個別に確認する。このレポートは確認用であり、ライセンス承認を自動化するものではない。追加 asset も別途確認し、レビュー完了後に maintainer が GitHub の draft Release を手動公開する。

## アプリから利用

既存の system 依存の名前は変更しない。公開後は次のように tag を指定し、アプリ側の mix.lock で固定する。

```elixir
{:nerves_system_rpi4,
 github: "piyopiyoex/nerves_system_rpi4_dsi_media",
 tag: "v2.1.0-dsi-media.0",
 runtime: false,
 targets: :rpi4}
```

`MIX_TARGET=rpi4 mix deps.get` と `MIX_TARGET=rpi4 mix firmware` で対応する system を解決する。artifact が存在しない場合はソースからの構築に戻るため、利用側の CI でログを確認する。

## 参考

- [上流 nerves_system_rpi4 v2.1.0](https://github.com/nerves-project/nerves_system_rpi4/tree/v2.1.0)
- [Nerves のカスタムシステム](https://nerves.hexdocs.pm/customizing-systems.html)
- [Buildroot manual: legal-info](https://buildroot.org/downloads/manual/manual.html#legal-info)
