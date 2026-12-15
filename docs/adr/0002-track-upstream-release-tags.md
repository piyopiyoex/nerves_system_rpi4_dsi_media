# ADR 0002: 上流の安定版タグを merge して追従する

- 日付: 2026-12-12
- 状態: 採用（実際の上流移行は別 PR で検証）

## 背景

Pi 3 / Pi 4 の fork は公式 Nerves システムに表示・映像機能と独自の配布基盤を加えている。上流は Linux や Buildroot のセキュリティ更新を継続する。更新のたびに fork 全体を作り直すと、独自設定や検証履歴が失われるおそれがある。

## 決定

- 公式の公開済み安定版 tag を基準にし、浮動する main は release の基準にしない。
- 上流 tag を別の名前空間に取得し、保守ブランチから作業ブランチを作って merge する。競合を自動解決しない。
- 2026-12-14 追記: 両 fork の全 PR を merge commit で取り込む。GitHub の squash merge / rebase merge を無効にし、上流更新 PR だけを例外扱いする運用を廃止する。独自作業の未公開 commit は、上流との祖先関係を維持したまま整理してよい。
- `just upstream-check-merge-policy` は設定を検査し、`just upstream-enforce-merge-policy` は明示的に対象 fork の設定を変更する。setup / update は設定不一致時に停止し、自動でリモート設定を変更しない。
- 新しい major.minor 系列は新しい保守ブランチで管理する。既存版・公開タグを変更しない。
- VERSION の上流部分と custom revision を対応させる。CI、下流アプリ、実機、対応ソースを確認してから公開する。
- 補助コマンドは準備・検査を担当し、公開判断は maintainer が行う。

## 代替案

| 案 | 判断 |
| --- | --- |
| 毎回 upstream の main を取り込む | 未リリース変更が混ざるため採用しない |
| 毎回 rebase / patch 再適用 | 独自履歴の書き換えや取り込み漏れを避けるため標準としない |
| PR ごとに merge / squash を使い分ける | 上流更新 PR の誤操作を防ぐため採用しない。全 PR を merge commit に統一する |
| 自動更新・自動公開 | 実機・対応ソース確認が必要なため採用しない |

## 結果

更新履歴と差分を Git で確認できる。競合や上流 API の変更は人が判断する必要がある。作業と検証は [上流更新手順](../upstream-maintenance.md) に従う。Nerves 2 への移行などで構築・配布 API が変化した際には、補助コマンドも再検証する。
