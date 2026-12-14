# 上流 Nerves システムの更新・リリース手順

## この文書の目的

公式 Nerves システム（upstream）に追従しながら、Pi 3 / Pi 4 の独自表示・映像機能を維持する。初めて担当する人でも同じ順序で作業できるようにする。作業は 1 リポジトリずつ行い、結果をもう一方でも確認する。

この手順は既存の Nerves 1 ベースの配布基盤を出発点とする。新しい上流でビルド API が変わった場合は、更新 PR 内で just / CI / 配布処理を適合させる。v2.2.5 への実際の移行は未実施である。

## 1. 基本を理解する

上流追従型の fork の考え方、merge の祖先関係、保守ブランチの役割は [Git 運用ガイド](git-workflow.md) を参照する。

| 用語 | 意味 |
| --- | --- |
| upstream | 公式の Nerves システム。Linux、Buildroot、OTP、セキュリティ更新の供給元 |
| fork / origin | 私たちが管理する独自リポジトリ |
| tag | 特定の commit に付ける版の目印。例: v2.2.5 |
| 保守ブランチ | 同じ上流 major.minor 系列を保守する場所。例: v2.2 |
| 更新ブランチ | 上流の取り込み・競合解決・検証を行う一時的な作業場所 |
| portable artifact | Nerves が取得する構築済みシステム。アプリ側の再構築時間を削減する |
| legal-info | 対応ソースとライセンスを確認するための Buildroot の資料 |

考え方は「公式システム ＋ 最小限の独自差分」。公式の更新を土台にし、DSI / DRM / FFmpeg / GStreamer 等の設定と、独自の配布基盤のみを維持する。

```mermaid
flowchart TD
  A[上流の安定版タグを確認] --> B[上流差分を読む]
  B --> C[更新ブランチで merge]
  C --> D[独自設定と構築基盤を調整]
  D --> E[VERSION と CHANGELOG を更新]
  E --> F[PR と CI・実機検証]
  F --> G[merge commit を保守ブランチに取り込む]
  G --> H[マージ後 CI 成功]
  H --> I[タグ push・draft Release]
  I --> J[対応ソース・実機確認後に公開]
  J --> K[公開 artifact の取得検証]
```

## 2. 準備

Linux の Nerves 開発環境、Git、GitHub CLI（gh）、just を準備する。gh auth login で対象 fork にアクセスできることを確認する。最初に既存の安定版が配布できる状態か確認する。現在の配布手順は [system-release.md](system-release.md) を参照する。

例では v2.1.0 ベースから v2.2.5 に更新する。実際には最新の安定版と現在の VERSION を確認して読み替える。

```sh
git switch v2.1
git pull --ff-only
just info
just upstream-setup
just upstream-check
```

upstream-setup は Pi 3 / Pi 4 に対応する公式 remote を登録する。既存の upstream URL が異なる場合は停止する。origin は fork のままにする。GitHub 上の最新版は毎回変わるため、表示された tag を確認し、作業中に別の最新版へ勝手に変更しない。

## 3. 上流の変更点を調べる

```sh
just upstream-diff v2.2.5
```

このコマンドは現在の VERSION から上流ベースを求め、両方のタグをローカルの upstream/ 名前空間に取得する。commit 一覧と差分を表示する。ブランチやファイルは変更しない。通常のタグや既存の upstream タグを強制上書きしない。

チェックすること:

- 上流の CHANGELOG に破壊的変更・セキュリティ更新・OTP / Buildroot / Linux の変更がないか。
- 独自変更と重なるファイルは何か。公式の新しい設定を古い設定で上書きしない。
- アプリや実機の互換性に影響があるか。

```sh
just upstream-audit
```

これは現在の上流タグからの独自差分を表示する。上流の履歴が HEAD に含まれない場合は停止する。独自差分を一つずつ説明できることが理想である。

## 4. 上流タグを取り込む

```sh
just upstream-update v2.2.5
git status
```

update は clean な保守ブランチ、origin の先端との一致、新しい公開済み安定版、上流履歴の祖先関係、既存ブランチとの衝突を検査する。新しい minor / major の場合は現在の保守ブランチ先端からローカルに v2.2 を作る。同じ系列内なら既存保守ブランチを使う。

その先端から update-upstream-v2.2.5 を作り、正確な上流 tag を git merge --no-ff --no-commit で取り込む。成功しても commit はしない。競合があれば停止する。自動 push、PR、公開は行わない。

### 競合の解決

競合とは、上流と fork が同じ付近を別々に編集したため Git が判断できない状態。git status と git diff を読み、必要な変更を両方残す。ファイル全体を ours / theirs で機械的に選ばない。

| ファイル | 確認すること |
| --- | --- |
| nerves_defconfig | 新しい kernel・firmware・Buildroot 設定と FFmpeg/GStreamer 等の独自設定 |
| linux-*.defconfig | DRM/KMS、DSI、framebuffer、backlight、touchscreen |
| fwup.conf.eex / fwup_include | overlay と firmware 更新、partition、上流の改善 |
| mix.exs / mix.lock | Mix app 名、上流依存、artifact site は fork、ソース fingerprint 対象 |
| config/config.exs | 新しい upstream bootstrap 設定 |
| CI / justfile | 上流の OTP / Elixir / bootstrap / artifact API と独自の検証・キャッシュ・公開基盤 |
| VERSION / CHANGELOG | 新しい版と上流・独自変更の記録 |
| REUSE.toml | 追加ファイルのライセンスと帰属 |

[独自カスタマイズ一覧](nerves-system-customization-details.md) と更新前の差分を参照する。必要なら Buildroot の menuconfig 等で設定を再生成して確認する。fwup の生成方法は使用中の上流版に従う。

特に v2.2.5 では Nerves 2 対応、artifact checksum、source fingerprint、config/config.exs、ビルド・配布コマンドが変わる。現在の Nerves 1 用 just artifact / legal-info / release-verify-published がそのまま使えるとは限らない。上流の CI と共有 action を確認し、Hex 公開や AWS / Blacksmith への依存は追加せずに適合させる。Nerves 1 / 2 の利用側との互換性も確認する。

### 中止・再開

```sh
git merge --abort
git switch v2.1
```

中止後も作業ブランチと新しい保守ブランチは残る。不要と確認できた場合のみ作業ブランチを削除する（未保存の作業を失うので注意）。既存作業ブランチがあると update は停止する。既に push したブランチを強制上書きしない。新しい保守ブランチが別 commit へ進んでいる場合は手動で統合方針を決める。

## 5. 版と release notes を更新する

| 種別 | VERSION | tag |
| --- | --- | --- |
| 上流更新 | 2.2.5-dsi-media.0 | v2.2.5-dsi-media.0 |
| 同じ上流で独自修正 | 2.2.5-dsi-media.1 | v2.2.5-dsi-media.1 |
| 次の上流更新 | 2.2.6-dsi-media.0 | v2.2.6-dsi-media.0 |

VERSION を手動で変更し、CHANGELOG.md に同じタグの見出し（例: ## v2.2.5-dsi-media.0）を追加する。公式の履歴と以前の独自版の記録は残す。上流の変更・独自変更・互換性の注意を簡潔に記載する。公開済みの版・タグ・artifact は上書きしない。

```sh
git status
git diff --check
git add <確認したファイル>
git diff --cached --check
git commit -m "Merge upstream v2.2.5"
just upstream-audit
just release-notes
just setup
just check
```

git add の山括弧は実際に確認したファイル名に置き換える。commit は上流タグを親に含む merge commit として残す。audit の差分は独自機能・運用上必要なものだけか確認する。

## 6. PR と検証

新しい系列の保守ブランチをまだ GitHub に作っていない場合、ローカルの v2.2（更新前の先端）を明示的に push する。同じ系列の場合は既存ブランチを使う。

```sh
# 新しい系列の場合のみ
git push -u origin v2.2

git push -u origin update-upstream-v2.2.5
gh pr create --base v2.2 --head update-upstream-v2.2.5 --title "Update to upstream v2.2.5"
```

PR には上流 tag と commit、変更の概要、独自差分、検証結果、未確認事項を記録する。レビューでは merge commit の履歴を維持する方法（GitHub の Create a merge commit 等）を選ぶ。上流取り込みを squash / rebase merge すると祖先関係が失われることがある。通常の独自変更 PR は squash してよい。

### 検証チェックリスト（PR にコピーする）

- [ ] 上流 tag が merge commit の祖先になっている
- [ ] 上流差分と独自差分を確認した
- [ ] VERSION、CHANGELOG、依存 lock、配布 URL を確認した
- [ ] REUSE、source check、Buildroot build、lint が成功した
- [ ] artifact / checksum / legal-info が生成された
- [ ] 下流アプリで firmware が構築できた（キャッシュなしの取得も確認）
- [ ] Pi 3 または Pi 4 の実機が起動し、DSI 表示・touch・描画が動く
- [ ] FFmpeg / GStreamer、RTSP、MP4 再生を必要な機能ごとに検証した
- [ ] 必要な firmware 更新・rollback を予備機で検証した
- [ ] 対応ソース・ライセンス・警告を確認した
- [ ] 未確認事項を記録した

実機確認は既存のアプリやテスト用 firmware を利用し、破壊的な更新を本番機で試さない。検証結果は docs/worklog に記録する。

## 7. マージから公開まで

```sh
git switch v2.2
git pull --ff-only
just upstream-audit
just release-notes
just release-check
just release-github
```

release-check は対象 commit の保守ブランチ push CI 成功を必須とする。release-github は確認後に注釈付きタグを push するだけで、タグ CI が draft を生成する。CI の成功だけで公開しない。`just release-status` と `just release-review` で draft の asset を取得・検証し、確認用レポートを作成する。既に取得済みの asset の検査には `just release-verify [保存先]` を使用する。draft の asset と checksum、実機結果、対応ソース・ライセンスの確認を [配布手順](system-release.md) に従って行い、maintainer が公開する。

新系列への切替が完了したら、GitHub の default branch、README の CI badge、下流アプリの参照、Dependabot の対象を必要に応じ更新する。古い保守ブランチは残す。

## 8. 公開後に確認する

```sh
# 公開タグの commit を clean な状態で checkout して実行
just release-verify-published
```

現在の Nerves 1 形式の公開済み portable archive と SHA256SUMS を一時ディレクトリに取得し、タグの commit と一致する checkout か確認し、checksum と tar の読み取りを検証する。draft は対象外。Nerves 2 の配布形式に変更する際はこのコマンドも適合させる。

さらに新規のアプリ環境から正しい tag を指定して mix deps.get / mix firmware を実行し、意図せずシステムをソース構築していないかログを確認する。公開後に問題が見つかったら既知の正常版へアプリ依存を戻し、修正版を新しい custom revision で配布する。公開済みタグ・asset を上書きしない。

## 9. コマンド早見表

| コマンド | 役割 |
| --- | --- |
| just / just --list | コマンド一覧 |
| just upstream-setup | upstream remote 登録 |
| just upstream-check | 最新安定版確認 |
| just upstream-diff TAG | 上流変更の確認 |
| just upstream-update TAG | ローカル更新ブランチ作成・未コミット merge |
| just upstream-audit [TAG] | 独自差分・上流履歴確認 |
| just check-upstream | 一時 Git repo と gh mock で補助スクリプトを検証 |
| just release-notes | リリースノート確認 |
| just release-check | タグ作成前の検査 |
| just release-github | 確認後にタグ push |
| just release-review [保存先] | draft の asset 取得・検証とレビュー資料の作成 |
| just release-verify [保存先] | 取得済み asset の検証 |
| just release-verify-published | 公開済み Nerves 1 artifact の取得・検証 |

## 参考

- [Nerves custom systems](https://nerves.hexdocs.pm/customizing-systems.html)
- [Pi 3 upstream releases](https://github.com/nerves-project/nerves_system_rpi3/releases)
- [Pi 4 upstream releases](https://github.com/nerves-project/nerves_system_rpi4/releases)
- [Git merge](https://git-scm.com/docs/git-merge)
- [ADR: 上流タグの追跡](adr/0002-track-upstream-release-tags.md)
