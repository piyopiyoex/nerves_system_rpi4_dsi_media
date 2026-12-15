# システムの構築とリリース

## 方針

Nerves 公式システムと同じ `artifact_sites: [{:github_releases, "..."}]`、Nerves 2 の `mix nerves.artifact.build`、`VERSION` と同じ名前のタグ、GitHub Releases を利用する。Mix package 名 `nerves_system_rpi4` は変更しない。独自の版は上流の版に `-dsi-media.N` を付ける。GitHub Releases はビルド済みシステムの配布にのみ使用し、Hex には公開しない。

| VERSION | Git タグ | 意味 |
| --- | --- | --- |
| `2.1.0-dsi-media.0` | `v2.1.0-dsi-media.0` | 上流 v2.1.0 ベースの初回版 |
| `2.1.0-dsi-media.1` | `v2.1.0-dsi-media.1` | 同じ上流版での独自改訂 |
| `2.1.1-dsi-media.0` | `v2.1.1-dsi-media.0` | 上流 v2.1.1 ベースの初回版 |
| `2.2.5-dsi-media.0` | `v2.2.5-dsi-media.0` | 上流 v2.2.5 ベースの初回版 |

Nerves の標準 resolver は `v<VERSION>` を検索する。公開済みの版、タグ、artifact を上書きしない。

v2.2.5 の更新では OTP 29.1.3、Elixir 1.20.5-otp-29、nerves_bootstrap 1.17.4 を使用する。AWS / Blacksmith には依存せず Ubuntu 24.04 の GitHub runner を使う。Nerves 2 の `mix nerves.artifact.build` は Docker container 内で Buildroot を構築する。`~/.nerves/dl` のダウンロードと `NERVES_CCACHE_DIR` の ccache（1 GiB）を再利用し、独自の完成済み portable archive と Buildroot 出力はキャッシュしない。方針と検証方法は [ADR 0001](adr/0001-keep-full-system-builds-in-ci.md) を参照する。

## ローカル構築

Linux の [Nerves 開発環境](https://nerves.hexdocs.pm/getting-started.html) 、利用可能な Docker または Podman、上記の BEAM 版、Hex、Rebar、just（CI は 1.59.0）、REUSE（CI は 6.2.0）を準備する。just は system 単体の Mix 実行時にアプリの MIX_TARGET を引き継がない。just は OS パッケージや BEAM のインストーラーではない。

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
| `just build` | Nerves 2 container 内でシステムを構築 |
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

`just check` は Buildroot の構築を行わない。artifact と legal-info の出力先は空のディレクトリを指定する。Nerves 2 の archive は `~/.nerves/dl/nerves_system_rpi4-VERSION/` に生成され、`just artifact` はその archive を指定先へコピーして SHA256SUMS を作る。`mix.exs` の `build_runner_opts` で `source all legal-info` を指定し、同じ container build 内で対応ソースの確認資料を生成する。`just legal-info` は Linux の `_build` 内の artifact build workspace からその資料を収集する。CI も同じレシピを使用し、公開処理のみ workflow 側に置く。

just を使用しない場合の標準コマンド:

```sh
unset MIX_TARGET
mix archive.install hex nerves_bootstrap 1.17.4 --force
mix deps.get --check-locked
mix nerves.artifact.build
mix nerves.system.lint nerves_defconfig
```

構築した archive の名前は `nerves_system_rpi4-portable-VERSION-CHECKSUM.tar.gz`。Nerves が決める名前を変更しない。末尾の fingerprint はソースを識別するもので、archive 自体の SHA-256 とは異なる。

この fork は Hex に公開せず、タグ CI で生成した archive と同じ実行で作成した SHA256SUMS を配布する。Nerves 2 の `artifact_checksum: true` は source package 内の `checksum.exs` を必要とするため、現行のタグ CI 方式では有効にしない。独立したビルドの archive がバイト単位で一致することは前提にしない。詳細は [ADR 0004](adr/0004-keep-release-checksums-with-artifacts.md) を参照する。

Linux の build workspace は `_build`、大きなレビュー資料は `deploy/` など永続ストレージに置く。`/tmp` が tmpfs の場合は大きな archive を保存しない。

## CI と公開

1. VERSION の上流 major.minor に対応する保守ブランチ（例: `v2.2`）への PR で CI の source package、Buildroot、lint、portable artifact、legal-info の結果を確認する。
2. 保守ブランチへの push CI が成功した commit に、`VERSION` と `CHANGELOG.md` の版に対応する `v2.2.5-dsi-media.0` のようなタグを作成する。
3. タグ push の CI は REUSE、タグの保守ブランチへの到達可能性、同じ実行で生成した portable archive と SHA256SUMS、Buildroot legal-info と legal-info.SHA256SUMS を検証して draft GitHub Release を作成する。自動公開しない。タグはマージ済みの対象 commit に付与する。
4. draft に保存された Buildroot の legal-info（CI artifact の保持期間は 14 日間）を確認し、manifest、ライセンス、対応ソースの収録漏れ・警告、パッチとビルド手順を確認する。必要な対応ソース・ライセンスを同じ release または継続的に取得できる適切な配布先に置く。Buildroot が生成する情報だけで十分とは限らない。各 asset が 2 GiB 未満でない場合は CI が停止する。検証可能な別の配布方法を用意し、公開前に対応ソースの配布条件を満たす。draft の legal-info には再配布できない内容が含まれる可能性があるため、必要に応じて公開前に除外・代替する。レビューが完了するまでは公開しない。
5. archive を実際のアプリの新規キャッシュで取得・構築し、実機起動、DSI/media の対象機能、必要に応じ OTA を確認する。draft の archive をテストする場合はローカル展開して `NERVES_SYSTEM` の参照先を設定するか、Nerves の artifact cache に正しい名前で配置する。
6. 実機と対応ソースのレビューを記録し、maintainer が draft を手動公開する。公開後、新規の環境で自動取得を確認する。

タグ作成には GitHub CLI（`gh auth login` 済み）を準備し、マージ済みの保守ブランチ（VERSION から自動判定。例: `v2.2`）で、ブランチ push の CI 成功後に次を実行する。

```sh
git switch v2.2
git pull --ff-only
just release-notes
just release-check
just release-github
```

VERSION と CHANGELOG、対象 origin、clean な作業ツリー、リモートのブランチ先端、既存のタグ・Release、対象 commit の保守ブランチ push CI の成功を検査する。タグの push には確認が必要で、既存のリモートタグは上書きしない。タグ作成後に push が失敗した場合は、同じ commit を指す注釈付きローカルタグで再試行できる。push 済みの場合は Actions の実行を確認し、必要なら失敗した run を再実行する。途中まで作成された draft が存在する場合は asset と checksum を確認して手動で復旧する（公開済みの asset を上書きしない）。GitHub Release の公開は CI とレビュー後に手動で行う。Hex への公開は不要。

## draft Release のレビュー

ライセンス・対応ソースの確認は [配布前チェック](license-compliance.md) に従う。独自のライセンス判定・ソース収集ツールは維持しない（[ADR 0003](adr/0003-keep-release-tooling-simple.md)）。

タグ CI の成功後に次を実行する。GitHub CLI の認証が必要で、タグや Release の変更は行わない。

```sh
just release-status
just release-review
```

既定の保存先は Git 管理外の `deploy/release-review/v<VERSION>/`。既に取得済みの asset があれば `just release-review /path/to/downloads` のように指定できる。既存ファイルは上書きせず、GitHub の asset digest と CI が生成した checksum manifest を確認する。不一致の場合は停止するため、原因を確認してから該当ファイルを手動で削除・再取得する。

`review.txt` に Buildroot の README、manifest.csv、host-manifest.csv とメディア関連設定をまとめる。必要に応じて archive 内のライセンス、ソース、パッチを個別に確認する。このレポートは確認用であり、ライセンス承認を自動化するものではない。追加 asset も別途確認し、レビュー完了後に maintainer が GitHub の draft Release を手動公開する。

## アプリから利用

既存の system 依存の名前は変更しない。公開後は次のように tag を指定し、アプリ側の mix.lock で固定する。

```elixir
{:nerves_system_rpi4,
 github: "piyopiyoex/nerves_system_rpi4_dsi_media",
 tag: "v2.2.5-dsi-media.0",
 runtime: false,
 targets: :rpi4}
```

`MIX_TARGET=rpi4 mix deps.get` と `MIX_TARGET=rpi4 mix firmware` で対応する system を解決する。artifact が存在しない場合の挙動は Nerves の版・設定によって異なるため、利用側の CI で自動取得と firmware 構築を確認する。

## 参考

- [上流 nerves_system_rpi4 v2.2.5](https://github.com/nerves-project/nerves_system_rpi4/tree/v2.2.5)
- [Nerves のカスタムシステム](https://nerves.hexdocs.pm/customizing-systems.html)
- [Buildroot manual: legal-info](https://buildroot.org/downloads/manual/manual.html#legal-info)
