# 配布時のライセンス・対応ソース確認

## 目的

GitHub Release の portable system は実行ファイルやライブラリを含む配布物である。Buildroot の legal-info は確認資料であって、ライセンス適合証明ではない。CI と SHA-256 が成功しても、対応ソースの不足や再配布条件の問題が残ることがある。

## 手順

Linux、Git、gh（認証済み）、just、Elixir / Erlang（システム構築と同じ環境）、GNU tar、curl を使用する。追加の言語ランタイム・Hex package は不要。保守ブランチから実行し、対象 VERSION のタグと CI を確認する。

```sh
just release-status
just release-license-review
just release-source-prepare
```

既に取得した asset があれば、各コマンドの末尾に保存先を指定する。既定は deploy/release-review/v<VERSION>/。既存の release-review も引き続き利用できる。新しいコマンドは既存 asset を検証し、不足時だけ取得する。タグ、Release、既存 archive は変更しない。

| 出力 | 用途 |
| --- | --- |
| license-review.txt | WARNING、manifest の確認候補、FFmpeg 等の設定、手動確認事項 |
| legal-info-files.txt | legal-info archive 内の path 一覧 |
| portable-files.txt | portable archive 内の path 一覧（入れ子の filesystem は未展開） |
| source-preparation/ | タグのソース、mix.lock、checksum を照合した Hex package、未収集事項と SHA256SUMS |
| toolchain-source-preparation/ | 実 toolchain の ct-ng.config / defconfig、固定 Crosstool-NG source、component archive と checksum、確認レポート |
| buildroot-source-preparation/ | 公式 Buildroot archive と detached signature、COPYING、実 buildroot.config、Nerves patch / script 一覧、確認レポートと SHA256SUMS |

レポートは GNU tar の一覧から archive 内の通常ファイルと、archive 内の一意な通常ファイルに解決できる hard link の存在を確認する。Buildroot は host / target のソースを hardlink-or-copy で収集するため、同一 source が tar 内で hard link になる場合がある。壊れた link、循環、重複名、symbolic link は収録済みと判定しない。Buildroot manifest の 1 package / 1 行の CSV 形式を扱い、壊れた行は拒否する。制御文字を含む path は tar の escape 表記を保持する。manifest の標準 path 規則に合わないものは確認候補になる。ファイル名の存在だけで正しいソースか、完全な対応ソースか、再配布が可能かは判断しない。処理失敗時には以前のレポートが残る場合があるため、終了コードを確認する。

source-prepare は現在の HEAD ではなく、release tag が指す commit の mix.lock と git archive を使用する。必要な commit がローカルにない場合はタグを取得して再実行する。Hex の外部 SHA-256 checksum と一致する Nerves、nerves_system_br、toolchain wrapper の package を取得する。既存の source-preparation は元タグの lock・対象・全ファイルの checksum を検証して再利用する。新しい Buildroot 資料は別ディレクトリに作成する。既存ディレクトリは上書きせず、不一致時は停止する。再作成時は確認して別の保存先を使うか、既存ディレクトリを退避する。

### Buildroot 本体の補完

`nerves_system_br` の lock checksum を再照合し、その package 内の `create-build.sh` が指定する公式 release 版を選ぶ。patch と build script は同じ検証済み Hex package に収録されているため二重取得しない。`NERVES-BR-FILES.txt` に対象一覧を保存する。公式 archive と `.sign` を HTTPS で取得し、COPYING と legal-info の実設定を別途保存する。`NERVES_BR_DL_DIR`（既定 `~/.nerves/dl`）に同名 archive がある場合は SHA-256 を比較し、不一致なら停止する。cache がない場合はその旨を記録する。

公式配布元は detached PGP signature を提供する。自分で計算した SHA-256 や cache の一致は出所の認証ではない。初回収集時に独立した信頼できる SHA-256 がない場合、`BUILDROOT-REVIEW.txt` に UNVERIFIED と明記する。maintainer が信頼できる鍵を別途確認したうえで、例えば `gpg --verify buildroot-2026.05.tar.gz.sign buildroot-2026.05.tar.gz` を実行し、検証結果を記録する。信頼済み SHA-256 が別途得られた場合は `NERVES_BUILDROOT_SHA256` 環境変数で照合できる。再実行では既存資料を検証するだけで、初回 report を書き換えない。後から得た認証の証跡は別途記録する。

Buildroot の source archive、署名、COPYING、設定と Nerves package は収集資料であり、patch 適用結果や実際に配布するバイナリとの完全な対応を自動証明しない。既存の SOURCE-REVIEW.txt は初回準備時の記録として保持し、Buildroot の補完状況は BUILDROOT-REVIEW.txt を参照する。

### Toolchain 対応ソースの補完

元の legal-info に収録された toolchain binary archive から実際の ct-ng.config、ct-ng.defconfig、版を取得する。Hex lock 照合済み wrapper の README の component 一覧と実設定の版を照合する。build.sh が固定する Crosstool-NG commit を Git で取得して archive 化し、その packages/<package>/<version>/chksum の SHA-256 に一致する component archive を収集する。既知の HTTPS 配布元のみ使用し、版・checksum は実資料から導出する。未対応 component、checksum の不足、不一致では停止する。Crosstool-NG の source-only 機能もあるが、bootstrap 用の追加依存や compiler の構築を避けるため、上流 checksum と archive を直接利用する。独自の Kconfig 解決は行わない。

既存 NERVES_BR_DL_DIR（既定 ~/.nerves/dl）の package 別 directory または直下に archive があれば checksum を照合して再利用する。別の機種で取得済みの toolchain-source-preparation を NERVES_TOOLCHAIN_SOURCE_CACHE に指定すると共通 component archive を再利用できる。cache を変更しない。既存の完成済み資料は対象・設定・全 checksum を再検証し、上書きしない。途中失敗時は一時資料を削除する。

COMPONENTS.tsv は package、version、license（上流 README の表記）、archive、Crosstool-NG SHA-256、取得元の一覧。元 toolchain と wrapper は既存 archive に保持する。Crosstool-NG の patch と source 内の license notice は収録されるが、実際の適用結果、追加 CT version key、配布 notice の完全性、再配布条件、上流 commit の信頼性は別途確認する。

## 手動確認

- Buildroot の正確な本体 archive、Nerves の追加 patch、ビルド・インストールを制御するスクリプト、設定と対応ソースを揃える。準備資料は公式 Buildroot archive と Nerves package を収集するが、署名の信頼性・patch 適用結果・実際の対応関係は手動確認する。
- toolchain の Hex package は wrapper であり、GCC、binutils、glibc 等の対応ソースではない。正確な Crosstool-NG 版、設定、patch、各コンポーネントのソースを収集し、ライセンス通知・対応関係の完全性を手動確認する。
- portable archive の実際の root filesystem、boot 領域、host tool 等と manifest を照合する。firmware archive 全体も個別の再配布条件を確認し、配布できない内容は公開しない。
- FFmpeg は設定だけでなく実バイナリの buildconf と linkage、告知、ライセンス、改変ソース、LGPL の再リンク等の条件を確認する。コーデック特許等は別の論点である。
- ソースが存在するだけでなく、バイナリに対応する内容と配布方法、ライセンス通知、追加 asset の条件、継続的な取得可能性を確認する。必要に応じて専門家に相談する。
- [システムの構築とリリース](system-release.md) の実機・公開前チェックも満たす。対応ソース不足や再配布条件が未解決なら draft を維持する。

公開用資料を生成する処理ではない。元の legal-info archive と checksum は保持し、除外や補足が必要な場合は別の配布用資料として管理し、その checksum を作成する。公開済み tag / asset の上書きは禁止する。公開判断は maintainer が行う。

## 参考

- [Buildroot manual: legal-info](https://buildroot.org/downloads/manual/manual.html#legal-info)
- [FFmpeg legal](https://ffmpeg.org/legal.html)
- [Nerves System BR](https://github.com/nerves-project/nerves_system_br)
- [Nerves toolchains](https://github.com/nerves-project/toolchains)
