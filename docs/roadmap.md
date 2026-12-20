# 実装ロードマップ・リスク管理（Roadmap）

作成日: 2026-12-20  
改訂日: 2026-12-20（内蔵 LLM 削除・ローカル連携 CLI / HTTP API / MCP 導入に合わせて更新）  
対象プロジェクト: LocalPlan（macOS 26+ 専用）  
関連資料: [要件定義書](requirements.md) / [アーキテクチャ設計書](architecture.md) / [セキュリティ設計書](security-and-privacy.md)

---

## 1. フェーズ構成概要

個人開発（週 20 時間程度の目安）を前提とし、最初にドキュメントとプロジェクト土台を固め、コア機能とローカル連携基盤（CLI / HTTP API）から段階的に積み上げる。

| フェーズ | 優先度 | 主なスコープ | 工数目安 | 状態 |
|---|---|---|---|---|
| **Phase 0: ドキュメント整備・プロジェクト土台** | 高 | 要件・技術・セキュリティ・ロードマップ文書、Git / `Local.xcconfig.template`、Xcode + ローカル SwiftPM 分割（`LocalPlanCLI` 雛形含む）、App Sandbox、共有データディレクトリ基盤、GRDB 接続、Swift Testing | 0.5〜1週（10〜20h） | **完了** |
| **Phase 1: 真の MVP（日次利用＆ローカル連携版）** | 高 | コア 10 テーブル CRUD、自動バックアップ付きマイグレーション、添付 SHA-256 管理＋GC、Kanban・Table・右インスペクタ・補助ウィンドウ・クイック入力、**JSON CLI & `localplan serve`（`127.0.0.1` REST API）**、GUI リアルタイム反映、セキュリティ実機検証 | 3.5〜4.5週（70〜90h） | 未着手 |
| **Phase 2: 計画・検索・可搬性・MCP 拡張** | 中 | Timeline / Calendar（`Canvas`＋期日ドラッグ）、FTS5 全文検索（`trigram`＋2文字以下 `LIKE`）、Cycles / Initiatives / カスタムフィールド / SavedView、JSON & Markdown エクスポート、**`localplan mcp`（stdio MCP サーバ）** | 2.5〜3.5週（50〜70h） | 未着手 |
| **Phase 3: ナレッジ・ローカルイベント連携** | 低〜中 | ローカル Docs（階層＋簡易リビジョン）、Notes（付箋キャンバス）、簡易ダッシュボード、Docs 向け CLI / API / MCP 操作、ローカルイベントストリーム（`localplan watch`） | 2〜3週（40〜60h） | 未着手 |

---

## 2. フェーズ別タスク・成果物・完了条件（DoD）

### Phase 0: ドキュメント整備・プロジェクト土台
- **タスク**:
  - [x] `README.md`、`docs/requirements.md`、`docs/architecture.md`、`docs/security-and-privacy.md`、`docs/roadmap.md` の作成・改訂
  - [x] Git 初期化、`.gitignore`（`Local.xcconfig`、ビルド成果物、`*.sqlite`、`*.token` 等を除外）、`Local.xcconfig.template` 作成
  - [x] 素の Xcode プロジェクト作成（最小対応 macOS 26.0、`Apple Development` 署名参照）
  - [x] ローカル SwiftPM パッケージ作成（`CoreDomain`, `Storage`, `AppState`, `AppFeatures`, `LocalPlanCLICore`, `LocalPlanCLI`）
  - [x] `LocalPlanApp` の App Sandbox 設定（`app-sandbox = true`, `files.user-selected.read-write = true`, `files.bookmarks.app-scope = true`, `network.*` 完全未付与）
  - [x] 共有データディレクトリ解決ロジック（GUI の Security-Scoped Bookmark 雛形、CLI の `--data-dir` / `LOCALPLAN_DATA_DIR`）
  - [x] GRDB.swift（7.12.1）追加と `PRAGMA foreign_keys = ON` + WAL + `busy_timeout = 5000` 接続スモークテスト
  - [x] Swift Testing 基盤と `LocalPlanCLI`（`localplan`）実行確認
- **完了条件（DoD）**:
  - 空のメインウィンドウが App Sandbox 有効かつ `network.*` 未付与でビルド・起動できる。
  - `localplan` バイナリがビルド・実行できる。
  - SwiftPM 単位の `swift test`（または Xcode テスト）がパスする。
  - 個人固有の `DEVELOPMENT_TEAM` 等が Git 管理下に存在しない。

### Phase 1: 真の MVP（日次利用＆ローカル連携版）
- **タスク**:
  - [ ] `croffasia/itsaplan` の対象テーブル・カラム詳細を必要に応じて再確認し、Phase 1 の 10 テーブル定義（および任意の `idempotency_key` テーブル）を確定
  - [ ] `Storage`: `DatabaseMigrator`、起動時自動バックアップ（`backup(to:)` / `VACUUM INTO`）＋失敗時ロールバック、全 Repository 実装
  - [ ] `Storage`: 添付 SHA-256 コンテンツアドレス保存、`QLThumbnailGenerator` キャッシュ、24時間猶予の孤立ファイル GC
  - [ ] `Storage`: コミット後の Darwin 通知送信＋GUI 側の受信・ファイル監視フォールバックの実機検証
  - [ ] `AppState`: `AppStore`（`@MainActor @Observable`）と Action 群、基本絞り込み・`LIKE` 検索、外部変更受信リロード
  - [ ] `AppFeatures`: Kanban ボード（`LazyHStack` / `LazyVStack` + `EquatableView` + 新 D&D API）、Table リスト（ソート・複数選択・編集セル切替）、右インスペクタ（`⌃⌘I`）、補助ウィンドウ（`WindowGroup(for:)`）、クイック入力パレット
  - [ ] `LocalPlanCLI`: JSON CLI（`project` / `column` / `issue` CRUD・移動・コメント、`--json`、終了コード規約）
  - [ ] `LocalPlanCLI`: `localplan serve`（`NWListener`、`127.0.0.1` 固定、Bearer トークン `0600`、`Host` 検証、CORS 無効、サイズ上限・タイムアウト、任意 `Idempotency-Key`）
  - [ ] テスト: Swift Testing ユニットテスト、過去スキーマフィクスチャの前方互換マイグレーションテスト、GUI/CLI 同時書き込み競合テスト、CLI / HTTP API セキュリティテスト
  - [ ] 検証: 3,000 件ダミーデータでの描画・操作性確認（Instruments）、[security-and-privacy.md](security-and-privacy.md) に基づく GUI 外部通信ゼロ & `localplan serve` バインド/認証の実機検証
- **完了条件（DoD）**:
  - [requirements.md](requirements.md) の「6. MVP（Phase 1）完了基準」のチェックリストを全項目クリアしている。

### Phase 2: 計画・検索・可搬性・MCP 拡張
- **タスク**:
  - [ ] `Storage`: `cycle`, `initiative`, `custom_field`, `issue_custom_field_value`, `saved_view` の追加マイグレーション
  - [ ] `Storage`: FTS5 仮想テーブル（`tokenize='trigram'`、トリガー同期）＋ 2 文字以下 `LIKE` フォールバック実装と検索性能ベンチマーク
  - [ ] `AppFeatures`: Timeline / Calendar ビュー（`Canvas` 一括描画＋期日ドラッグオーバーレイ）
  - [ ] `AppFeatures`: Cycles（未完了繰越）・Initiatives・カスタムフィールド編集・SavedView 保存／呼出
  - [ ] `Storage` / `AppFeatures`: JSON フルエクスポート／インポート、Frontmatter 付き Markdown エクスポート（添付相対リンク）
  - [ ] `LocalPlanCLI`: `localplan mcp`（stdio MCP サーバ）および CLI / HTTP API への FTS5 検索・Cycles・カスタムフィールド対応追加
- **完了条件（DoD）**:
  - 日本語 1〜2 文字および 3 文字以上の検索が 3,000 件規模で実用速度で返る。
  - JSON エクスポートしたデータを新規空 DB にインポートし、全リレーションと添付ファイル参照が復元できる。
  - Claude Code 等のローカル MCP クライアントから `localplan mcp` 経由でチケット検索・登録・更新・コメント追加ができる。

### Phase 3: ナレッジ・ローカルイベント連携
- **タスク**:
  - [ ] `Storage` / `AppFeatures`: Docs（Markdown 階層、Issue 参照、簡易リビジョン）、Notes（付箋キャンバス）、簡易ダッシュボード
  - [ ] `LocalPlanCLI`: Docs 向け CLI / HTTP API / MCP 操作追加
  - [ ] `LocalPlanCLI`: ローカルイベントストリーム（`localplan watch` 等、stdout JSON Lines で変更イベント通知）
- **完了条件（DoD）**:
  - Docs / Notes / ダッシュボードが既存 Issue と連携して動作する。
  - 外部システムがローカルで Docs 参照およびチケット変更イベントの購読をできる。

---

## 3. リスク・未検証事項トラッキング表

### 3.1 解消・確定済み事項
| 項目 | 結果・確認日 |
|---|---|
| 最小対応 macOS バージョン | macOS 26.0+ 専用に確定（2026-12-20） |
| データ永続化方式 | GRDB.swift（SQLite + WAL + `busy_timeout` + FTS5）に確定（2026-12-20） |
| AI・外部連携方針 | **内蔵 LLM は削除**。JSON CLI + `localplan serve`（`127.0.0.1` HTTP API）+ 将来 `localplan mcp`（stdio）のコア共有方式（案1-A）に確定（2026-12-20） |
| 署名・公開方針 | 自分専用（`Apple Development` 署名）＋公開リポジトリ（`Local.xcconfig` 分離）に確定（2026-12-20） |
| SQLite FTS5 有効状態 | ローカル環境（macOS 27.2.1 / SQLite 3.54.0）にて **`ENABLE_FTS5` 有効を確認済み**（2026-12-20） |

### 3.2 残存リスク・今後の検証事項
| 領域 | 内容・懸念 | 対応タイミング・方針 |
|---|---|---|
| **参照元詳細調査** | `croffasia/itsaplan` の `[projectKey]` 配下の個別サブ画面や各 `pgTable` の詳細カラム・制約定義は未精査 | Phase 1 のテーブル設計着手時に該当ファイルを直接確認し、必要カラムを補完する |
| **GUI / CLI 共有ディレクトリ＆通知** | macOS 26+ App Sandbox 環境での Security-Scoped Bookmark 永続性、SQLite WAL 同時アクセス時の `busy_timeout` 挙動、および Darwin 通知の Sandbox 受信可否は実機未検証 | Phase 1 初期のプロトタイプで実機検証し、Darwin 通知が制限される場合はファイルシステム監視（`-wal` 更新監視）を主経路として切り替える |
| **`localplan serve` の HTTP 実装堅牢性** | `Network.framework`（`NWListener`）上の自前 HTTP/1.1 パーサは異常リクエスト・分割パケット・Keep-Alive のエッジケースに注意が必要 | Phase 1 で単体テストを厚めに整備し、保守負担が高い場合は最小依存の軽量 HTTP ライブラリ採用を再検討する |
| **macOS 26+ 新 D&D API** | 新 D&D API（`dragContainer` / `dropDestination(for:isEnabled:action:)` / `onDropSessionUpdated`）やファイルドロップにおける実機挙動・既知不具合（一時ファイル名化等）が未検証 | Phase 1 初期のプロトタイプ段階で Kanban D&D とファイルドロップを実機検証する |
| **日本語 1〜2 文字検索性能** | `trigram` が機能しない 1〜2 文字クエリは `LIKE` フォールバックとなるため、大量データ時の応答速度劣化リスクがある | Phase 2 で 3,000 件規模のダミーデータによるベンチマークを実測し、必要ならインデックスや検索デバウンスを調整する |
| **大量データ描画性能** | `Table` の編集セルや Kanban カード大量表示時の実測 FPS が未計測 | Phase 1〜2 で 3,000 件規模ダミーデータを用いて Instruments でプロファイリングする |
| **公開リポジトリの衛生** | 誤って `DEVELOPMENT_TEAM` や個人パス、ローカル検証 DB、`serve.token` をコミットするリスク | Phase 0 で `.gitignore` と `Local.xcconfig.template` を整備し、コミット前に差分確認を徹底する |
