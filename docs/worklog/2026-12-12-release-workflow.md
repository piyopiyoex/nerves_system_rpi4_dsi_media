# リリース手順の標準化

初回の custom release 前に、既存の v2.1 の構築・配布基盤を維持したまま将来の保守ブランチに対応する。VERSION から保守ブランチを導出し、マージ後の push CI 成功をタグ作成の条件とする。REUSE を CI の依存 job にして、ライセンス検査に失敗した場合は構築・draft 作成を行わない。

タグ CI はタグと VERSION の整合性、保守ブランチからの到達可能性、system と legal-info の checksum、asset サイズを確認する。review 資料を draft Release に添付し、Actions artifact の期限切れで資料を失わないようにする。公開は従来どおり手動レビュー後。legal-info だけで対応ソースの要件を満たしたとはみなさない。

既存の v2.1.0-dsi-media.0 の版、依存、DSI/media 構成、公開済みの Git 履歴は変更しない。上流更新は別の PR で行う。
