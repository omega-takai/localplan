# 技術仕様・アーキテクチャ設計書（Architecture）

作成日: 2026-12-20  
改訂日: 2026-12-20（内蔵 LLM 削除・GUI + CLI コア共有・ローカル API/MCP 設計へ更新）  
対象プロジェクト: LocalPlan（macOS 26+ 専用）  
関連資料: [要件定義書](requirements.md) / [セキュリティ設計書](security-and-privacy.md) / [ロードマップ](roadmap.md)

---

## 1. アーキテクチャ全体方針

- **純 Swift / SwiftUI ＋ コア共有ヘッドレス CLI**: The Composable Architecture（TCA）等の大型状態管理フレームワークは採用せず、Apple 標準の `@Observable` + `@MainActor` 軽量 Store と単方向 Action 駆動で構築する。`CoreDomain` と `Storage` は **GUI アプリ（`LocalPlan.app`）** と **ローカル CLI バイナリ（`localplan`）** で完全に共有する。
- **内蔵 LLM なし・外部連携の責務分離**: AI 機能や外部サービス（Chatwork / Slack 等）との通信コードは一切持たず、ローカル連携インターフェース経由で別プロセスへ委譲する。
- **最小外部依存**: 永続化層の必須外部依存は **GRDB.swift** の 1 本を基本とする。`localplan serve` は `Network.framework`（`NWListener`）による標準フレームワーク中心の実装を第一案とし、CLI 引数パースは必要に応じて最小限の標準処理または公式 `swift-argument-parser` を Phase 0 で選定する。
- **macOS 26.0+ 専用**: 最小ターゲットを macOS 26.0 に固定し、macOS 15 以前のフォールバック分岐を持たせない。`Observations` や新 D&D API を直接利用してコードベースを簡潔に保つ。

---

## 2. プロジェクト・モジュール構成

素の Xcode プロジェクト（`.xcodeproj`、薄い App ターゲットのみ）と、ローカル SwiftPM パッケージによるモジュール分離を採用する。XcodeGen 等の補助ツールは導入しない。

### 2.1 モジュール依存関係

```mermaid
flowchart TD
    App["LocalPlanApp (Xcode GUI App Target)"]
    CLI["LocalPlanCLI (localplan Executable: CLI / serve / mcp)"]
    Features["AppFeatures (SwiftUI Views / Commands / Transferable)"]
    State["AppState (@Observable AppStore / Use Cases)"]
    Storage["Storage (GRDB / SQLite WAL / FTS5 / Attachment GC)"]
    Domain["CoreDomain (Entities / Actions / Protocols)"]
    GRDB["GRDB.swift (External SPM)"]

    App --> Features
    App --> State
    App --> Storage
    Features --> State
    Features --> Domain
    State --> Domain
    CLI --> Storage
    CLI --> Domain
    Storage --> Domain
    Storage --> GRDB
```

### 2.2 各ターゲットの責務

| ターゲット | 依存先 | 主な責務 |
|---|---|---|
| `CoreDomain` | Foundation のみ | 値型エンティティ、Action 列挙型、Repository プロトコル、並び順計算・入力バリデーション等の純粋ロジック |
| `Storage` | `CoreDomain`, `GRDB.swift` | SQLite 接続・WAL / `busy_timeout` 設定、マイグレーション・自動バックアップ、Repository 実装、FTS5 全文検索、添付 SHA-256 保存と GC、JSON / Markdown エクスポート（Phase 2）、DB 変更通知（Darwin 通知） |
| `AppState` | `CoreDomain` | `@MainActor @Observable final class AppStore`、単方向 `send(_ action:)`、ユースケース調停、エラー状態管理、外部変更通知受信時のリロード調停 |
| `AppFeatures` | `CoreDomain`, `AppState` | SwiftUI ビュー群（Kanban / Table / Inspector / Timeline / Calendar / Quick Input / Docs / Notes）、`Commands`、`Transferable` 定義 |
| `LocalPlanCLI` | `CoreDomain`, `Storage`（SwiftUI 非依存） | `localplan` 実行ファイル：JSON CLI、`localplan serve`（`127.0.0.1` HTTP REST API）、`localplan mcp`（Phase 2: stdio MCP サーバ）、`localplan watch`（Phase 3） |
| `LocalPlanApp` | `AppFeatures`, `AppState`, `Storage`, `CoreDomain` | `@main` エントリポイント、依存注入（DI）、`WindowGroup` 定義、Security-Scoped Bookmark 管理、Entitlements、`Info.plist` のみを薄く保持 |

---

## 3. 状態管理と UI アーキテクチャ

### 3.1 状態管理（Observation + 単方向フロー）
- **`@MainActor @Observable final class AppStore`** にアプリ状態と `send(_ action:)` を集約し、`.environment(store)` で View 階層へ注入する。
- View の `body` が実際に参照したプロパティ単位で差分再描画されるため、`ObservableObject` よりも不要な再描画を抑えられる。
- macOS 26+ 標準の `Observations` を活用し、トランザクショナルな状態変化を `AsyncSequence` として扱うユースケース（例: 自動保存デバウンス、フィルタ条件変更監視）に適用する。
- ドラッグ中のホバー位置、入力中のパレット検索文字列、開閉状態など一時的な UI 状態はローカル `@State` に閉じ込め、`AppStore` の全体更新を引き起こさない。

### 3.2 macOS ネイティブの画面骨格
- メインウィンドウ: `WindowGroup` 内に `NavigationSplitView`（左サイドバー: プロジェクト・ビュー切替・保存ビュー）＋中央コンテンツ領域＋右端 `.inspector(isPresented:content:)`（`InspectorCommands` / `⌃⌘I` 対応）。
- 補助ウィンドウ: `WindowGroup(for: Issue.ID.self)` と `openWindow` により、任意の Issue を独立ウィンドウで開いて集中編集可能にする。
- キーボード操作: メニューバー操作は `Commands` と `.keyboardShortcut(_:modifiers:)` に集約する。

### 3.3 ビュー別描画パフォーマンス設計

| ビュー | 採用 API / 構造 | パフォーマンス・操作性対策 |
|---|---|---|
| **Kanban ボード** | 横スクロール `LazyHStack` ＋ 各列縦 `LazyVStack` ＋ Core Transferable ＋ 新 D&D API（`dragContainer(for:in:_:)` / `dropDestination(for:isEnabled:action:)` / `onDropSessionUpdated(_:)`） | カードは表示要約のみの `Equatable` 値型とし、`EquatableView` で無関係カードの再描画を遮断。ドラッグ中のドロップ先ハイライトのみローカル `@State` に留め、ドロップ確定時にのみ DB と Store を一括更新 |
| **Table リスト** | SwiftUI `Table`（`init(of:sortOrder:columnCustomization:columns:rows:)`） | 複数選択・列ソート・列幅調整を OS 標準で提供。インライン編集は選択行／編集モードのセルのみ `TextField` に切り替え、数千行での常時入力部品生成を回避 |
| **Timeline / Calendar（Phase 2）** | `Canvas`（必要に応じ `drawingGroup`） | 目盛り線・グリッド・週末帯・バー背景を一括描画しビュー数を削減。期日ドラッグ中は差分オフセットのみ軽量オーバーレイで動かし、ドロップ終了時に日付確定 |
| **右インスペクタ** | `.inspector(isPresented:content:)` | 選択中 Issue のみバインドし、一覧スクロールや他カードの再描画と分離 |
| **クイック入力パレット** | 軽量オーバーレイ ＋ `.keyboardShortcut` | 補完・フィルタ状態をパレット専用サブビュー内の `@State` に閉じ込め、背後ビューの再描画を防止 |

---

## 4. データモデル・永続化設計（GRDB.swift / SQLite）

### 4.1 データベース設定と複数プロセス同時アクセス方針
- **依存**: `GRDB.swift` v7 系（Swift 6.1+ / Xcode 16.3+ 対応）。
- **接続設定**:
  - `PRAGMA foreign_keys = ON`（参照整合性を DB レベルで強制）
  - **WAL モード**（`LocalPlan.app` と `localplan` / `localplan serve` 間の読み書き並行性とクラッシュ耐性を確保）
  - **`busy_timeout = 5000`（5,000ms）**（別プロセスが書き込み中でも即 `SQLITE_BUSY` にせず待機）
  - 書き込みトランザクションは極力短く保ち、添付ファイルのコピー・ハッシュ計算等の重い I/O はトランザクション外で実施する。
- **主キー**: UUID または ULID（エクスポートの可読性と衝突回避のため `TEXT` 型を基本とし、Swift 側で型安全な ID ラッパーを定義）。
- **並び順**: 列および Issue の並び順は `position`（`REAL` または Fractional Indexing 文字列）で管理し、並び替え時の更新行数を最小化する。
- **日時**: ISO-8601 UTC 文字列または Unix Epoch ミリ秒で統一保存する。

### 4.2 共有データディレクトリ設計（GUI / CLI 共用）
macOS では App Sandbox 内の他アプリコンテナに対するアクセスが TCC 等で保護・制限されるため、GUI と CLI で同一データベースを安全に共有する保存先設計を採用する。

- **ディレクトリ構造**:
  - `<DATA_DIR>/localplan.sqlite`（＋ `-wal` / `-shm`）
  - `<DATA_DIR>/attachments/<sha256先頭2文字>/<sha256>`
  - `<DATA_DIR>/backups/`（マイグレーション前の自動バックアップ）
  - `<DATA_DIR>/serve.token`（`localplan serve` 用 Bearer トークン、`0600`）
- **ディレクトリ権限**: `<DATA_DIR>` は所有者限定パーミッション（`0700`）を推奨・検証する。
- **参照解決**:
  - **GUI アプリ（`LocalPlan.app`）**: 初回起動時にユーザーが保存先フォルダを選択し、`com.apple.security.files.user-selected.read-write` ＋ **Security-Scoped Bookmark** でアクセス権を永続保持する。なお、CLI 連携を使わない単体試用向けにコンテナ内デフォルト（`<Application Support>/<bundle-id>/`）を案内する選択肢もあるが、連携前提時はユーザー選択ディレクトリを必須とする。
  - **CLI（`localplan` / `localplan serve` / `localplan mcp`）**: `--data-dir <path>` → 環境変数 `LOCALPLAN_DATA_DIR` → ユーザー設定ファイル（例: `~/.config/localplan/config.json`）の優先順位で同一 `<DATA_DIR>` を解決する。

### 4.3 ER 図（Phase 1 コア＋Phase 2/3 拡張）

```mermaid
erDiagram
    project ||--o{ project_column : has
    project ||--o{ issue_type : defines
    project ||--o{ issue : contains
    project ||--o{ label : defines
    project ||--o{ cycle : plans
    project ||--o{ custom_field : defines
    project ||--o{ saved_view : stores
    project ||--o{ document : owns
    project ||--o{ note_board : owns

    project_column ||--o{ issue : groups
    issue_type ||--o{ issue : categorizes
    cycle ||--o{ issue : schedules
    initiative ||--o{ issue : aligns
    issue ||--o{ issue : "parent_id (subtask)"

    issue ||--o{ issue_label : tagged
    label ||--o{ issue_label : applied_to

    issue ||--o{ issue_checklist_item : has
    issue ||--o{ issue_link : "source_issue_id"
    issue ||--o{ issue_link : "target_issue_id"
    issue ||--o{ issue_attachment : attaches
    issue ||--o{ issue_activity : logs
    issue ||--o{ issue_custom_field_value : stores
    custom_field ||--o{ issue_custom_field_value : defines

    document ||--o{ document : "parent_id (hierarchy)"
    document ||--o{ document_revision : versions
```

### 4.4 テーブル一覧とフェーズ区分

#### Phase 1（MVP 対象: 10 テーブル）
| テーブル名 | 主なカラム・制約・インデックス |
|---|---|
| `project` | `id` (PK), `key` (UNIQUE, 例: `LP`), `name`, `description`, `next_issue_number` (INTEGER), `is_archived`, `created_at`, `updated_at` |
| `project_column` | `id` (PK), `project_id` (FK -> `project`, CASCADE), `name`, `category` (`backlog`/`todo`/`in_progress`/`done`/`canceled`), `position`, `color_token` |
| `issue_type` | `id` (PK), `project_id` (FK -> `project`, CASCADE), `name`, `icon_name`, `color_token`, `is_default` |
| `issue` | `id` (PK), `project_id` (FK -> `project`, CASCADE), `number` (`UNIQUE(project_id, number)`), `column_id` (FK -> `project_column`), `issue_type_id` (FK -> `issue_type`), `parent_id` (FK -> `issue`, NULL 可, SET NULL), `title`, `body_markdown`, `priority` (0..4), `due_date`, `position`, `created_at`, `updated_at`, `archived_at`。インデックス: `(project_id, column_id, position)`, `(parent_id)`, `(due_date)` |
| `label` | `id` (PK), `project_id` (FK -> `project`, CASCADE), `name` (`UNIQUE(project_id, name)`), `color_token` |
| `issue_label` | `issue_id` (FK -> `issue`, CASCADE), `label_id` (FK -> `label`, CASCADE)。複合 PK `(issue_id, label_id)` |
| `issue_checklist_item` | `id` (PK), `issue_id` (FK -> `issue`, CASCADE), `title`, `is_done`, `position` |
| `issue_link` | `id` (PK), `source_issue_id` (FK -> `issue`, CASCADE), `target_issue_id` (FK -> `issue`, CASCADE), `kind` (`blocks`/`relates`/`duplicates`)。`UNIQUE(source_issue_id, target_issue_id, kind)`、自己リンク禁止 `CHECK(source_issue_id <> target_issue_id)` |
| `issue_attachment` | `id` (PK), `issue_id` (FK -> `issue`, CASCADE), `sha256` (INDEX), `original_name`, `mime_type`, `byte_size`, `created_at` |
| `issue_activity` | `id` (PK), `issue_id` (FK -> `issue`, CASCADE), `kind` (`comment`/`status_changed`/`created`/`updated` 等), `body_markdown`, `metadata_json`, `created_at`, `updated_at`。インデックス: `(issue_id, created_at)` |

※ 冪等性キー（`Idempotency-Key`）を永続化する場合は、`idempotency_key` テーブル（`key` PK, `issue_id`, `created_at`）を補助的に追加するか、Phase 1 実装時にテーブル設計へ組み込む。  
※ Phase 2 で `issue` に `cycle_id`, `initiative_id`, `start_date` を追加マイグレーションする。

#### Phase 2 / 3（拡張対象: 8 テーブル）
| フェーズ | テーブル名 | 主な役割 |
|---|---|---|
| Phase 2 | `cycle` | プロジェクト内の期間管理（`start_date`, `end_date`, `status`）と未完了繰越 |
| Phase 2 | `initiative` | 横断目標（タイトル・説明・状態・目標日） |
| Phase 2 | `custom_field` | プロジェクト単位のカスタム項目定義（型: テキスト／数値／日付／選択） |
| Phase 2 | `issue_custom_field_value` | `(issue_id, custom_field_id)` に対するカスタム値保存 |
| Phase 2 | `saved_view` | フィルタ・ソート・グルーピング・ビュー種別を JSON で保存 |
| Phase 3 | `document` | 階層型 Markdown ドキュメント（`parent_id` 自己参照、Issue 参照リンク） |
| Phase 3 | `document_revision` | ドキュメントの簡易変更履歴スナップショット |
| Phase 3 | `note_board` | 付箋キャンバスデータ（ノード座標・内容・色のローカル保存） |

### 4.5 添付ファイル管理（RustFS 代替）
- **配置先**: `<DATA_DIR>/attachments/<sha256先頭2文字>/<sha256>`
  - 実体はハッシュ値によるコンテンツアドレス形式で不変保存し、同一ファイルの重複保存を排除する。
  - DB の `issue_attachment` にはメタデータ（`sha256`, `original_name`, `mime_type`, `byte_size`）のみを保持する。
- **サムネイルキャッシュ**: `LocalPlan.app` の `~/Library/Caches/<bundle-id>/thumbnails/` 配下に `QLThumbnailGenerator` で再生成可能なキャッシュとして生成する。
- **孤立ファイル GC**: `issue_attachment.sha256` の参照集合とディスク上の実ファイルを突合し、未参照状態かつ作成・最終参照から一定猶予（既定 24 時間）を超えたファイルのみを削除する。

### 4.6 日本語対応全文検索（FTS5）
- 2026-12-20 のローカル環境調査にて、macOS 標準 SQLite 3.54.0 で **`ENABLE_FTS5` が有効**であることを確認済み。
- SQLite FTS5 の既定トークナイザ `unicode61` は日本語を分かち書きできないため、外部コンテンツ型仮想テーブル（`content=`）に **`tokenize='trigram'`** を指定し、`AFTER INSERT / UPDATE / DELETE` トリガーで `issue`（タイトル・本文）および `issue_activity`（コメント本文）と同期する。
- **`trigram` の制約対策**: `trigram` は 3 文字未満のクエリで `MATCH` が機能しないため、**クエリ長が 2 文字以下の場合は `LIKE` フォールバック**を自動選択するハイブリッド検索とする。
- Phase 1 では最小限の基本検索（`LIKE`）から開始し、Phase 2 で FTS5 インデックスおよびハイブリッド検索へ切り替える。

### 4.7 マイグレーションと自動バックアップ
- GRDB の `DatabaseMigrator` を使用し、スキーマ変更はバージョン単位の前方互換マイグレーションとして定義する。
- 起動時に未適用のマイグレーションが存在する場合、**適用前に必ず SQLite Online Backup API（GRDB の `backup(to:)`）または `VACUUM INTO` でタイムスタンプ付きスナップショット**を `<DATA_DIR>/backups/` 配下へ作成する。
  - 稼働中 SQLite ファイルの単純ファイルコピーは WAL 未反映・破損リスクがあるため禁止する。
- マイグレーション失敗時は処理を進めず、ユーザーへバックアップ復元または終了を案内してデータ破損を防ぐ。
- テストスイートには過去スキーマバージョンの DB フィクスチャを固定保存し、現行バージョンへの移行を検証する。

### 4.8 可搬エクスポート／インポート（Phase 2）
- **JSON フルエクスポート**: 全テーブルとメタ情報（スキーマバージョン、エクスポート日時、添付ファイル一覧＋SHA-256 マニフェスト）をまとめ、完全復元を可能にする。
- **Markdown エクスポート**: ロックイン回避・人間可読用として、1 Issue = 1 ファイル（YAML Frontmatter 付き）＋ 添付ファイルへの相対リンクで出力する。

---

## 5. ローカル連携アーキテクチャ（CLI / HTTP API / 将来 MCP）

Chatwork / Slack 連携システムや会社の Claude Code など外部システムと、LocalPlan 本体を疎結合に連携させるための全体構成を示す。

```mermaid
flowchart LR
    Chat["Chatwork / Slack 連携システム (別プロセス)"]
    Agent["Claude Code 等 (別プロセス)"]
    Serve["localplan serve (127.0.0.1 HTTP REST API)"]
    CLI["localplan (JSON CLI)"]
    MCP["localplan mcp (Phase 2: stdio MCP)"]
    Core["CoreDomain + Storage"]
    DB[("Shared Data Dir (SQLite WAL + Attachments)")]
    GUI["LocalPlan.app (App Sandbox / network.* 未付与)"]

    Chat -->|"Bearer Auth + JSON"| Serve
    Agent -->|"stdout / stdin JSON"| CLI
    Agent -.->|"Phase 2: stdio"| MCP
    Serve --> Core
    CLI --> Core
    MCP -.-> Core
    Core --> DB
    GUI <-->|"Security-Scoped Bookmark"| DB
    Core -.->|"Darwin 通知 / ファイル監視"| GUI
```

### 5.1 JSON CLI 設計（Phase 1: `localplan`）
常駐プロセスやポート解放なしで、スクリプト・Claude Code から即座に実行できる。

- **コマンド体系（案）**:
  - `localplan project list [--json]`
  - `localplan project create --key LP --name "LocalPlan" [--json]`
  - `localplan column list --project LP [--json]`
  - `localplan issue list --project LP [--column todo] [--priority high] [--query "..."] [--json]`
  - `localplan issue get <LP-12 | uuid> [--json]`
  - `localplan issue create --project LP --title "..." [--body "..."] [--column todo] [--priority medium] [--due 2026-12-31] [--label bug] [--idempotency-key "..."] [--json]`
  - `localplan issue update <LP-12 | uuid> [--title "..."] [--body "..."] [--priority ...] [--due ...] [--json]`
  - `localplan issue move <LP-12 | uuid> --column in_progress [--json]`
  - `localplan issue comment add <LP-12 | uuid> --body "..." [--json]`
- **入出力規約**:
  - `--json` 指定時は stdout に構造化 JSON のみを出力し、診断ログは stderr へ分離する。
  - エラー時は `{ "error": { "code": "...", "message": "..." } }` を出力し、非ゼロの明確な終了コード（例: `2`=引数エラー、`3`=対象未検出、`4`=競合・制約違反、`5`=DB 障害）を返す。

### 5.2 ローカル HTTP REST API 設計（Phase 1: `localplan serve`）
Chatwork / Slack 連携システム等の別プロセスから REST JSON API でチケット操作を行うためのローカル専用サーバ。

- **実装方針**:
  - Apple 標準の `Network.framework`（`NWListener`）上で **`127.0.0.1`（ループバック）固定** の軽量 HTTP/1.1 JSON サーバを構成する（外部 HTTP クライアント・送信コードは一切含めない）。
  - `0.0.0.0` や `::` へのバインドは仕様・実装レベルで禁止する。
  - リクエストボディサイズ上限（例: 1 MB）と接続タイムアウトを設ける。
- **エンドポイント（案）**:
  | メソッド | パス | 用途 |
  |---|---|---|
  | `GET` | `/v1/health` | 死活確認（バージョン・スキーマバージョン。認証有無は Phase 1 実装時に最小情報へ限定） |
  | `GET` | `/v1/projects` | プロジェクト一覧 |
  | `POST` | `/v1/projects` | プロジェクト作成 |
  | `GET` | `/v1/projects/:key/columns` | 列一覧 |
  | `GET` | `/v1/issues` | Issue 一覧・絞り込み（`project`, `column`, `priority`, `q`, `limit`, `offset`） |
  | `POST` | `/v1/issues` | Issue 作成（任意 `Idempotency-Key` ヘッダで二重起票防止） |
  | `GET` | `/v1/issues/:idOrKey` | Issue 詳細取得 |
  | `PATCH` | `/v1/issues/:idOrKey` | Issue 更新・列移動 |
  | `POST` | `/v1/issues/:idOrKey/comments` | コメント・活動メモ追加 |
- **認証と防御（詳細は [docs/security-and-privacy.md](security-and-privacy.md)）**:
  - 起動時または初回生成したランダム Bearer トークン（`<DATA_DIR>/serve.token`、パーミッション `0600`、または環境変数 `LOCALPLAN_API_TOKEN`）を必須とし、不一致時は `401 Unauthorized`。
  - **`Host` ヘッダ厳格検証**: `127.0.0.1:<port>` / `localhost:<port>` 以外は `403 Forbidden`（DNS Rebinding 対策）。
  - **CORS ヘッダ非出力**および `Content-Type: application/json` 必須化（CSRF 対策）。

### 5.3 stdio MCP サーバ設計（Phase 2: `localplan mcp`）
Claude Code 等のローカル MCP クライアントから、ネットワークポートを一切開かずに `stdio`（標準入出力 JSON-RPC）で直接チケットを操作する。

- **想定ツール群**: `list_projects`, `list_columns`, `search_issues`, `get_issue`, `create_issue`, `update_issue`, `move_issue`, `add_issue_comment`（Phase 3 で Docs 系ツールを追加）。
- 実装は `CoreDomain` / `Storage` をそのまま呼び出すため、`localplan serve` を起動しなくても動作する。

### 5.4 GUI とのリアルタイム同期
1. `localplan` / `localplan serve` / `localplan mcp` が SQLite トランザクションをコミット完了後、Darwin 通知（`CFNotificationCenterGetDarwinNotifyCenter`、通知名例: `<bundle-id>.databaseDidChange`）を送信する。
2. 起動中の `LocalPlan.app` は通知を受信（＋必要に応じて `<DATA_DIR>` の `-wal` 変更に対するファイルシステム監視をフォールバック併用）し、デバウンス後に `AppStore` の変更分または一覧を再取得して UI を更新する。
3. Darwin 通知が App Sandbox 環境で期待どおり届くかは Phase 1 初期に実機検証する（[docs/roadmap.md](roadmap.md) 参照）。

---

## 6. テスト・ビルド・公開リポジトリ運用設計

### 6.1 テスト戦略
- **Swift Testing**（`@Test` / `@Suite` / パラメータ化テスト）を採用し、SwiftPM ターゲット単位で並列実行する。
- 重点検証対象：
  - `CoreDomain`: 状態遷移、Issue 連番採番、並び順（`position`）計算、リンク自己参照禁止等の不変条件。
  - `Storage`: CRUD、FK 制約・カスケード削除、添付重複排除と GC 猶予判定、FTS5 + 2 文字以下 `LIKE` フォールバック、過去スキーマフィクスチャからの自動バックアップ付き移行、**複数接続からの WAL 同時書き込み競合テスト**。
  - `AppState`: Action 適用後の状態整合性とエラーハンドリング。
  - `LocalPlanCLI`: CLI JSON 入出力・終了コード、HTTP API の認証拒否（`401`）・`Host` 検証（`403`）・サイズ上限・CRUD・冪等性キー動作。

### 6.2 署名と公開リポジトリ設定分離
- **署名方式**: 個人利用・ローカルビルドでは **`Apple Development`** 署名を使用する。`Ad-hoc`（Sign to Run Locally）はビルドごとに Designated Requirement（DR）が変化し、TCC 権限の再確認が発生するため採用しない。
- **公開リポジトリ運用（`Local.xcconfig`）**:
  - `DEVELOPMENT_TEAM` やカスタム `PRODUCT_BUNDLE_IDENTIFIER` などの個人固有値、ローカルの API トークン・設定ファイルはコミットしない。
  - Phase 0 で `Local.xcconfig.template` をリポジトリに配置し、実体 `Local.xcconfig` は `.gitignore` で除外する。
