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
| **Phase 1: 真の MVP（日次利用＆ローカル連携版）** | 高 | コア 10 テーブル CRUD、自動バックアップ付きマイグレーション、添付 SHA-256 管理＋GC、Kanban・Table・右インスペクタ・補助ウィンドウ・クイック入力、**JSON CLI & `localplan serve`（`127.0.0.1` REST API）**、GUI リアルタイム反映、セキュリティ実機検証 | 3.5〜4.5週（70〜90h） | **実装完了（手動 UI 操作・Instruments 計測待ち）** |
| **Phase 2: 計画・検索・可搬性・MCP 拡張** | 中 | Timeline / Calendar（`Canvas`＋期日ドラッグ）、FTS5 全文検索（`trigram`＋2文字以下 `LIKE`）、Cycles / Initiatives / カスタムフィールド / SavedView、JSON & Markdown エクスポート、**`localplan mcp`（stdio MCP サーバ）** | 2.5〜3.5週（50〜70h） | **実装完了（手動 UI 操作・Instruments 計測待ち）** |
| **Phase 3: ナレッジ・ローカルイベント連携** | 低〜中 | ローカル Docs（階層＋簡易リビジョン）、Notes（付箋キャンバス）、簡易ダッシュボード、Docs 向け CLI / API / MCP 操作、ローカルイベントストリーム（`localplan watch`） | 2〜3週（40〜60h） | **実装完了（手動 UI 操作・Instruments 計測待ち）** |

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
  - [x] Phase 1 の 10 テーブル定義＋`idempotency_key` テーブルを `v1_core_schema` で実装
  - [x] `Storage`: `DatabaseMigrator`、起動時自動バックアップ（`pool.backup(to:)`、`0600`）、全 `WorkspaceRepository` 実装
  - [x] `Storage`: 添付 SHA-256 コンテンツアドレス保存（重複排除・`0600`）、`QLThumbnailGenerator` サムネイル表示、24時間猶予の孤立ファイル GC
  - [x] `Storage`: コミット後の Darwin 通知送信＋GUI 側の `DatabaseChangeObserver`（Darwin 通知＋ディレクトリ監視・150ms デバウンス）実装・統合テスト済み
  - [x] `AppState`: `AppStore`（`@MainActor @Observable`）と全 Action 群、基本絞り込み・`LIKE` 検索、外部変更受信リロード
  - [x] `AppFeatures`: Kanban ボード（`LazyHStack` / `LazyVStack` + `EquatableView` + macOS 26+ 新 D&D API）、Table リスト（ソート・複数選択・選択セル編集切替）、右インスペクタ（`⌃⌘I`・ネイティブ Markdown プレビュー）、補助ウィンドウ（`WindowGroup(for:)`）、クイック入力パレット（`⌘K`）、`Commands`
  - [x] `LocalPlanCLI`: JSON CLI（`project` / `column` / `issue` CRUD・移動・コメント、`--json`、終了コード規約）
  - [x] `LocalPlanCLI`: `localplan serve`（`NWListener`、`127.0.0.1` 固定、Bearer トークン `0600`、`Host` 検証、CORS 無効、サイズ上限・タイムアウト、任意 `Idempotency-Key`）
  - [x] テスト: Swift Testing ユニットテスト（9 スイート / 28 テスト）、`v0_meta` → `v1_core_schema` 自動バックアップ移行テスト、複数接続同時採番テスト、CLI / HTTP API セキュリティ・実ソケットテスト
  - [x] 検証（自動・実プロセス）: 3,000 件ベンチマーク（Debug ビルド実測: 投入 72ms / 全件取得 277ms / 列+優先度フィルタ 11ms / 日本語 `LIKE` 検索 3.4ms）、`codesign` Entitlements 検証（`app-sandbox = true`, `network.*` 不在）、`localplan serve` 実プロセス検証（`lsof` で `127.0.0.1` LISTEN のみ・`serve.token` `0600`・`curl` `401`/`403`/`200`/CORS 不在）
  - [ ] 手動検証（残存）: GUI 実起動での D&D 操作感・App Sandbox 下での Darwin 通知受信、Activity Monitor / `nettop` / LuLu 監視、Instruments での描画 FPS 実測
- **完了条件（DoD）**:
  - [requirements.md](requirements.md) の「6. MVP（Phase 1）完了基準」のうち、手動 UI / Instruments 確認を除く実装・自動検証・セキュリティ検証をクリア済み。

### Phase 2: 計画・検索・可搬性・MCP 拡張
- **タスク**:
  - [x] `Storage`: `cycle`, `initiative`, `custom_field`, `issue_custom_field_value`, `saved_view` の追加マイグレーション（`v2_planning_and_fts5`、移行前自動バックアップ付き）
  - [x] `Storage`: FTS5 仮想テーブル（`tokenize='trigram'`、トリガー同期・`rebuild`）＋ 2 文字以下 `LIKE` フォールバック実装と検索性能ベンチマーク（3,000 件 Debug 実測: 投入 203ms / 全件取得 294ms / Todo+Urgent フィルタ 11.6ms / FTS5 `'緊急レビュー'` 3.4ms / `LIKE` `'緊急'` 3.5ms）
  - [x] `AppFeatures`: Timeline / Calendar ビュー（`Canvas` 一括描画＋ドラッグによる日程シフト／期日 D&D）
  - [x] `AppFeatures`: Cycles（未完了繰越）・Initiatives・カスタムフィールド編集・SavedView 保存／呼出
  - [x] `Storage` / `AppFeatures`: JSON フルエクスポート／インポート（SHA-256 添付検証・2 パス `parent_id` 復元・FTS5 再構築）、Frontmatter 付き Markdown エクスポート（添付相対リンク）
  - [x] `LocalPlanCLI`: `localplan mcp`（stdio MCP サーバ、12 ツール）および CLI / HTTP API への FTS5 検索・Cycles・Initiatives・カスタムフィールド・Export/Import 対応追加
  - [ ] 手動検証（残存）: Timeline / Calendar ビューの実機操作感・Instruments での描画 FPS 実測、Claude Code 等実 MCP クライアントとの接続確認
- **完了条件（DoD）**:
  - 日本語 1〜2 文字および 3 文字以上の検索が 3,000 件規模で実用速度で返る（自動ベンチマークで 3.4ms〜3.5ms を確認済み）。
  - JSON エクスポートしたデータを新規空 DB にインポートし、全リレーションと添付ファイル参照が復元できる（`WorkspaceExporterTests` / `MCPAndPhase2CLITests` で確認済み）。
  - `localplan mcp` 経由で JSON-RPC `initialize` / `tools/list` / `tools/call`（検索・登録・更新・コメント・Cycle 繰越）が動作する（自動テスト・実バイナリスモークテストで確認済み）。

### Phase 3: ナレッジ・ローカルイベント連携
- **タスク**:
  - [x] `Storage` / `AppFeatures`: Docs（Markdown 階層、Issue 参照、簡易リビジョン・復元、FTS5 日本語検索）、Notes（付箋キャンバス）、簡易ダッシュボード（KPI・分布バー・Cycle 進捗・直近期日）
  - [x] `LocalPlanCLI`: Docs 向け CLI / HTTP API / MCP 操作追加（MCP 16 ツール）
  - [x] `LocalPlanCLI`: ローカルイベントストリーム（`localplan watch`、stdout JSON Lines で変更イベント通知）
  - [ ] 手動検証（残存）: Docs / Notes / Dashboard の実機操作感・Instruments 描画計測、外部プロセスとの長時間 `localplan watch` 連携確認
- **完了条件（DoD）**:
  - Docs / Notes / ダッシュボードが既存 Issue と連携して動作する（自動テストで確認済み）。
  - 外部システムがローカルで Docs 参照およびチケット変更イベントの購読をできる（`Phase3CLIWatchAndDocsTests`・実バイナリ `localplan watch --from-start --once` スモークテストで確認済み）。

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
| 3,000 件ベンチマーク＆`DateFormatting` 最適化 | `ISO8601DateFormatter` キャッシュ化により Debug ビルドで全件取得 **1,155ms → 277ms**、日本語 `LIKE` 検索 **12ms → 3.4ms** を実測（2026-12-20） |
| `localplan serve` バインド・認証実機検証 | `lsof` で `127.0.0.1` LISTEN のみ（外部接続ゼロ）、`serve.token` `0600`、`curl` で `401`/`403`/`200`・CORS 非返却を確認済み（2026-12-20） |
| `LocalPlan.app` Entitlements 検証 | `codesign` で `app-sandbox = true`, `files.user-selected.read-write = true`, `files.bookmarks.app-scope = true`, `network.*` 完全不在を再確認済み（2026-12-20） |
| Phase 2 FTS5 3,000 件ベンチマーク | Debug ビルドで投入 **203ms** / 全件取得 **294ms** / フィルタ **11.6ms** / FTS5 `'緊急レビュー'` **3.4ms** / `LIKE` `'緊急'` **3.5ms** を実測（2026-12-20） |
| `localplan mcp` スモーク検証 | 実バイナリ `localplan mcp` に対する stdio JSON-RPC `initialize` / `tools/list`（12 ツール→Phase 3 で 16 ツール）応答を確認済み（2026-12-20） |
| `localplan watch` スモーク検証 | 実バイナリ `localplan watch --from-start --once` にて `project.created` / `issue.created` / `document.created` のコンパクト JSON Lines 出力を確認済み（2026-12-20） |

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
