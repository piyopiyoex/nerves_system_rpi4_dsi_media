# Git 運用ガイド — 上流追従型の fork を保守する

この文書は、Pi 3 / Pi 4 のカスタム Nerves システムを保守するための Git の考え方と、履歴の読み方を説明する。Git の基本操作を知っているが、上流に追従する fork の保守は初めてという開発者を想定する。

実際の更新・リリース作業は [上流更新手順](upstream-maintenance.md) に従う。ここでは v2.1.0 から v2.2.5 への更新を例にする。図の commit は説明用で、実際の履歴を省略している。

## 1. 公式システムに必要な差分だけを加える

私たちのシステムは公式 Nerves システムを土台とする。Linux、Buildroot、OTP などの更新はできるだけ公式に任せ、DSI 表示、DRM、映像機能、GitHub Releases による配布など、必要な独自差分だけを維持する。

```mermaid
flowchart TD
    U[公式 Nerves システム / upstream] --> F[私たちの fork / downstream]
    D[DSI・DRM・映像機能] --> F
    R[独自の構築・配布基盤] --> F
    F --> A[カスタム Nerves システム]
```

独自差分が増えるほど、上流更新時に確認する範囲も増える。上流が同等の機能を提供するようになった場合は、独自実装を削除できないか検討する。独自差分の内容は [カスタマイズ概要](nerves-system-customization-details.md) を参照する。

## 2. remote・ブランチ・タグを区別する

| 用語 | このリポジトリでの意味 |
| --- | --- |
| upstream | 公式の GitHub リポジトリを指す remote 名 |
| origin | 私たちの fork を指す remote 名 |
| commit | ファイルの状態と親 commit を記録したもの |
| ブランチ | 作業に伴って移動する commit の目印 |
| タグ | 特定の版の commit を指す目印。公開後は変更しない |
| HEAD | 現在 checkout している commit（通常は現在のブランチの先端） |
| merge base | merge の際に使う共通祖先 |

Pi 3 の例では、origin は `piyopiyoex/nerves_system_rpi3_dsi_media`、upstream は `nerves-project/nerves_system_rpi3` を指す。Pi 4 ではそれぞれ rpi4 のリポジトリを指す。

```sh
git remote -v
git branch -avv
git status
```

通常、私たちは upstream から変更を取得し、origin に作業を push する。`git fetch` は履歴や参照を取得する操作であり、現在の作業ファイルに変更を取り込む操作ではない。

### 上流タグの名前空間

上流の `v2.2.5` と独自の `v2.2.5-dsi-media.0` を区別し、意図しないタグの上書きを防ぐため、補助コマンドは公式タグをローカルの `refs/tags/upstream/` に取得する。

| 参照 | 意味 |
| --- | --- |
| `refs/tags/upstream/v2.2.5` | 取得した公式 v2.2.5 のタグ |
| `refs/heads/v2.2` | 独自版の保守ブランチ |
| `refs/remotes/origin/v2.2` | 最後に取得した origin の v2.2 ブランチ |
| `refs/tags/v2.2.5-dsi-media.0` | 独自リリースのタグ |

`upstream/v2.2.5` はこの fork の補助コマンドが付けるタグ名であり、Git が標準で作る remote-tracking branch ではない。通常の `git fetch upstream` だけでこの名前のタグが作られるとは限らない。

## 3. なぜ上流の安定版タグを merge するのか

上流の `main` は日々変化する。公開済みの安定版タグを選ぶことで、どの公式 commit を土台にしたかを特定できる。上流版の途中の commit を一つずつ cherry-pick したり、ファイルをコピーして fork を作り直したりする必要はない。

Git は共通祖先、上流の変更、私たちの変更という三つの状態を比較する（three-way merge）。例えば、次のように異なる設定を変更した場合は、両方の変更を自動的に取り込めることがある。

| 設定（説明用） | 共通祖先 | 新しい upstream | 独自版 | merge 後の目標 |
| --- | --- | --- | --- | --- |
| Linux kernel | 旧版 | 新版 | 旧版 | 新版 |
| DSI | 無効 | 無効 | 有効 | 有効 |
| 映像機能 | 無効 | 無効 | 有効 | 有効 |

同じ箇所の変更を Git が統合できない場合は競合となる。`git status` と `git diff` で確認し、上流の改善と必要な独自設定を両方残す。ファイル全体を機械的に `ours` / `theirs` で選ばない。

競合がなくても機能の整合性までは保証されない。Git はテキストを統合できても、kernel と DSI ドライバの互換性や Buildroot の構築結果までは判断できないため、CI・下流アプリ・実機で確認する。

## 4. merge commit と祖先関係を残す

通常の merge commit は、取り込み先の commit と取り込んだ commit の二つの親を持つ。ファイルの内容だけでなく「どの履歴を取り込んだか」が記録される。

```mermaid
graph LR
    A[上流 v2.1.0] --> U[上流 v2.2.5]
    U --> V[次の上流版]
    A --> C[独自変更]
    C --> M[merge commit]
    U --> M
    M --> N[次の merge]
    V --> N
```

次回の上流更新では、前回取り込んだ v2.2.5 が新しい共通祖先となる（次の上流版が v2.2.5 の子孫である場合）。Git はすでに取り込んだ上流履歴と、その後の変更を区別できる。

一方、squash merge は変更内容を一つの commit にまとめるが、上流 commit を親として記録しない。次の図では独自版のファイルが同じ内容になっていても、上流 v2.2.5 は独自版の祖先ではない。

```mermaid
graph LR
    A[上流 v2.1.0] --> U[上流 v2.2.5]
    U --> V[次の上流版]
    A --> C[独自変更]
    C --> S[squash commit]
    U -. 内容のみ .-> S
```

この場合、Git が古い共通祖先を使い続け、次回の更新で不要な競合や差分の再確認が発生する可能性がある。rebase merge も元の merge commit の祖先関係を維持する方法ではない。

### この fork の PR は merge commit に統一する

上流更新 PR だけを例外扱いすると、誤って squash merge する可能性がある。そのため [ADR 0002](adr/0002-track-upstream-release-tags.md) で全 PR を merge commit に統一する。GitHub 上では squash merge と rebase merge を無効にする。

通常の独自修正でも同じ方式を使う。未公開の独自作業 commit をローカルで整理することは可能だが、上流 merge commit を消したり、公開済みの履歴を書き換えたりしない。GitHub 上の squash merge とローカルで未公開 commit を整理する操作は別の話である。

設定の検査は `just upstream-check-merge-policy` で行う。設定変更が必要な場合のみ、管理権限のある maintainer が `just upstream-enforce-merge-policy` を実行する。具体的な手順は [上流更新手順](upstream-maintenance.md) を参照する。

## 5. 保守ブランチ・作業ブランチ・リリースタグ

| 名前の例 | 用途 |
| --- | --- |
| `v2.1` | 上流 2.1 系列の独自版を保守する |
| `v2.2` | 上流 2.2 系列の独自版を保守する |
| `update-upstream-v2.2.5` | 上流を取り込み、検証する一時的な作業ブランチ |
| `v2.2.5-dsi-media.0` | 公開版を特定するタグ |

新しい major.minor 系列では、現在の保守ブランチの先端から新しい保守ブランチと更新ブランチを作る。同じ系列内の更新では保守ブランチを新設せず、更新ブランチだけを作る。

```mermaid
graph LR
    A[上流 v2.1.0] --> U[上流 v2.2.5]
    A --> B[独自変更・旧リリース]
    B --> C[更新前の保守ブランチ先端]
    C --> D[上流取り込み merge]
    U --> D
    D --> E[修正・検証]
    C --> P[PR の merge commit]
    E --> P
    C -.-> O[v2.1]
    P -.-> N[v2.2]
    P -.-> T[v2.2.5-dsi-media.0]
```

実線は commit の親子関係、点線は参照が指す commit を示す。上流取り込みの merge と、更新ブランチを保守ブランチに取り込む PR の merge は別の操作である。リリースタグは PR の取り込み後、保守ブランチの CI が成功した対象 commit に付ける。

旧系列のブランチと公開タグは残す。ただし、ブランチを残すこと自体は、その系列への継続的な修正提供を約束するものではない。

### バージョンの読み方

`v2.2.5-dsi-media.0` の `2.2.5` は公式の版、`dsi-media` は独自版の識別子、末尾の `0` は独自版の改訂番号を表す。VERSION には先頭の `v` を付けない。

| 変更 | 次のタグの例 | 保守ブランチ |
| --- | --- | --- |
| 上流 2.2.5 の初回取り込み | `v2.2.5-dsi-media.0` | `v2.2` |
| 同じ上流版で独自修正 | `v2.2.5-dsi-media.1` | `v2.2` |
| 次の patch 版を取り込む | `v2.2.6-dsi-media.0` | `v2.2` |
| 次の minor 版を取り込む | `v2.3.0-dsi-media.0` | `v2.3` |

後半二つの上流版は説明用の例である。`-dsi-media.0` は SemVer 上では prerelease 識別子だが、この fork では GitHub のタグを指定して配布する独自版の命名に使用している。

## 6. Git の履歴と差分を自分で確認する

補助コマンドの内部でも基本的な Git 操作を使っている。問題が起きたときは、次のコマンドで状態を確認できる。

以下は対象の上流タグを `just upstream-diff` や `just upstream-audit` で取得済みの場合の例である。実際の VERSION と対象タグに合わせて読み替える。

### 履歴を見る

```sh
git log --graph --oneline --decorate --all
git log --first-parent --oneline v2.2
```

前者は上流と独自版の履歴のつながりを、後者は保守ブランチ側の主な履歴を表示する。`v2.2` が存在しない場合は現在の保守ブランチに読み替える。

### 上流の変更と独自差分を区別する

```sh
# 公式 v2.1.0 から公式 v2.2.5 への変更
git diff --stat refs/tags/upstream/v2.1.0 refs/tags/upstream/v2.2.5

# 公式 v2.2.5 と現在の commit の違い（merge 完了後）
git diff --stat refs/tags/upstream/v2.2.5 HEAD
git diff refs/tags/upstream/v2.2.5 HEAD
```

前者はこれから取り込む上流変更、後者は取り込んだ後に私たちが維持する差分を調べるためのもの。`just upstream-audit` は祖先関係も確認し、commit だけでなく追跡対象ファイルの作業ツリーの差分も表示する。未追跡ファイルは `git status` で確認する。

### 祖先関係を確認する

```sh
git merge-base --is-ancestor refs/tags/upstream/v2.2.5 HEAD
```

このコマンドは成功時も何も表示しない。終了ステータスが `0` なら公式タグの commit が HEAD の祖先であり、`1` なら祖先ではない。参照が存在しないなどのエラーは別の非ゼロ値になる。Fish では直後に `echo $status`、Bash では `echo $?` で終了ステータスを確認できる。

上流取り込み commit の親は `git show --no-patch --format='%h %p %s'` に対象の commit を渡して確認できる。ただし、HEAD が後続の修正 commit なら親は一つでも問題ない。祖先関係の検査は HEAD が merge commit であることを要求しない。

## 7. 日常の運用で迷ったとき

| 状況 | 対応 |
| --- | --- |
| 上流の新しい安定版が出た | `just upstream-check`、`just upstream-diff TAG` で確認する |
| 独自差分を確認したい | `just upstream-audit` を使う |
| 更新作業を始めたい | clean な保守ブランチから `just upstream-update TAG` を使う |
| merge の競合が発生した | `git status` で確認し、解決するか `git merge --abort` で中止する |
| PR を取り込みたい | 対象 fork と merge 方式を明示する（`gh pr merge --repo ... --merge`） |
| 上流を取り込めたか不安 | `git merge-base --is-ancestor` または `just upstream-audit` で確認する |
| 公開済みの版に不具合がある | 既知の正常版に戻すか、新しい改訂番号で修正版を公開する |

`just upstream-update` は `git merge --no-ff --no-commit` を実行する。自動で競合を解決せず、commit・push・PR 作成・公開もしない。merge を中止しても作成済みのブランチは残るため、既存作業を確認してから再開する。未確認の作業を `reset --hard` や強制 push で消さない。

作業の順序、CI の検証項目、公開条件は [上流更新手順](upstream-maintenance.md) と [システムの構築とリリース](system-release.md) に従う。

## 参考

- [ADR 0002: 上流の安定版タグを merge して追従する](adr/0002-track-upstream-release-tags.md)
- [Git のブランチとマージの基本](https://git-scm.com/book/ja/v2/Git-のブランチ機能-ブランチとマージの基本)
- [git merge](https://git-scm.com/docs/git-merge)
- [git merge-base](https://git-scm.com/docs/git-merge-base)
