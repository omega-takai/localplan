# 要件定義書（Requirements）

作成日: 2026-12-20  
改訂日: 2026-12-20（内蔵 LLM 削除・ローカル連携 CLI / HTTP API / MCP 方針へ更新）  
対象プロジェクト: LocalPlan（macOS 26+ ネイティブ・完全ローカル向けプロジェクト管理アプリ）  
関連資料: [アーキテクチャ設計書](architecture.md) / [セキュリティ設計書](security-and-privacy.md) / [ロードマップ](roadmap.md)

---

## 1. 目的と背景

### 1.1 解決したい課題
日々のプロジェクト管理やタスク整理において、以下を両立させたいという課題がある。
- 社外秘情報や個人タスクを外部クラウドサービスへ預けず、コンテナや外部データベースサーバーの運用保守も避けたい。
- 一方で、同一 Mac 上で動く別システム（Chatwork / Slack 連携ツールや、会社管理の Claude Code 等）から、**GUI 操作に頼らずローカル API / CLI 経由でチケット登録・参照・更新を行いたい**。

### 1.2 本プロジェクトの目的
OSS のプロジェクト管理ツール [croffasia/itsaplan](https://github.com/croffasia/itsaplan)（2026-12-20 時点の実査で PostgreSQL / Drizzle スキーマ 138 テーブル・API 54 モジュールを抱えるマルチテナント構成）をベースに、以下を満たす **独立した完全ローカルの macOS ネイティブ・プロジェクト管理アプリ** を構築する。

1. **サーバーレス・単体完結**: Docker・PostgreSQL・RustFS（S3 互換）を一切不要とする。
2. **外部送信ゼロの独立コア**: GUI アプリ（`LocalPlan.app`）は App Sandbox により外部通信権限を一切持たず、外部サービスとの通信は別システム側へ責務分離する。
3. **GUI 非依存のローカル連携**: ヘッドレス CLI バイナリ（`localplan`）とコア・DB を共有し、GUI を閉じていても JSON CLI・ローカル HTTP REST API・将来 stdio MCP からチケットを操作できる。
4. **軽快な操作性**: 数百〜数千件のタスクでもフレーム落ちしないネイティブ SwiftUI UX を実現する。
5. **段階的な拡張性**: コアの Issue 管理とローカル連携インターフェースから最小限のスコープで立ち上げ、計画・ナレッジ機能を後から安全に追加できる土台を整える。

---

## 2. 確定した設計判断（意思決定サマリー）

| 項目 | 決定事項 | 補足・理由 |
|---|---|---|
| **最小対応 macOS バージョン** | **macOS 26.0+ 専用** | macOS 15 以前のフォールバック分岐を持たず、`Observations` や新 D&D API 等をシンプルに直接採用する |
| **データ永続化方式** | **GRDB.swift（SQLite + WAL + FTS5）** | 参照整合性・明示的マイグレーション・FTS5 全文検索・Online Backup API・`busy_timeout` による複数プロセス共有を確保する |
| **MVP スコープと進め方** | **MVP は絞り込み、ドキュメント作成を最初に行う** | Phase 1 は Issue 管理＋Kanban＋Table＋右インスペクタ＋クイック入力＋基本ローカル連携（JSON CLI & `localplan serve`）に集中する |
| **AI・外部システム連携方針** | **内蔵 LLM は持たず、ローカル連携インターフェースで疎結合に連携する** | AI 処理（チケット起票補助、Chatwork / Slack 返信作成等）は外側の Claude Code 等が担う。LocalPlan は JSON CLI + ローカル HTTP API（`localplan serve`）+ 将来 stdio MCP（`localplan mcp`）を提供する |
| **ローカル連携方式** | **コア共有の CLI バイナリ（案1-A）** | GUI 非起動時でも利用可能。GUI アプリ本体（`LocalPlan.app`）は `network.client` / `network.server` ともに完全未付与を維持する |
| **利用形態・公開・署名** | **自分専用（`Apple Development` 署名）＋公開リポジトリ共有** | 「使いたい人はどうぞ」の OSS として公開し、個人の `DEVELOPMENT_TEAM` / Bundle ID は `Local.xcconfig` で Git 管理から分離する |

---

## 3. 機能要件（フェーズ別スコープ）

### 3.1 Phase 0: ドキュメント整備・プロジェクト土台
- 要件定義書・アーキテクチャ設計書・セキュリティ設計書・ロードマップ・README の整備。
- Git リポジトリ初期化、`.gitignore`、`Local.xcconfig.template` による署名設定分離。
- 素の Xcode プロジェクト（薄い App ターゲット）＋ローカル SwiftPM パッケージ分割（GUI ターゲットおよび `LocalPlanCLI` 雛形）。
- `LocalPlan.app` の App Sandbox 有効化（`network.client` / `network.server` 完全未付与）。
- 共有データディレクトリ設計の土台（GUI 側のユーザー選択＋Security-Scoped Bookmark、CLI 側の `--data-dir` / `LOCALPLAN_DATA_DIR`）。
- GRDB.swift の組み込み、最小スキーマ起動（WAL + `foreign_keys` + `busy_timeout`）・Swift Testing 基盤。

### 3.2 Phase 1: 真の MVP（日次利用可能版）

#### データ管理・CRUD 要件
| 領域 | 要件内容 |
|---|---|
| **Project 管理** | 作成・参照・更新・アーカイブ。短い識別子（Project Key、例: `LP`）とプロジェクト内の Issue 連番（`LP-1`, `LP-2`, ...）を自動採番する |
| **Column（ステータス列）管理** | プロジェクト単位での列の CRUD・並び順変更。各列はカテゴリ種別（`backlog` / `todo` / `in_progress` / `done` / `canceled`）を持つ |
| **Issue 管理** | 作成・参照・更新・削除（またはアーカイブ）。タイトル、Markdown 本文、状態列（`column_id`）、優先度（`none` / `low` / `medium` / `high` / `urgent`）、Issue 種別（`issue_type_id`）、期日（`due_date`）、並び順（`position`）を保持する |
| **サブタスク** | `Issue.parent_id` による自己参照でサブタスク階層を表現する |
| **チェックリスト** | Issue 単位のチェックリスト項目（テキスト・完了フラグ・並び順）の追加・編集・完了切替・並び替え・削除 |
| **ラベル** | プロジェクト単位のラベル（名前・色）の管理と、Issue への多対多付与・解除 |
| **Issue リンク** | Issue 間の関連リンク（`blocks` / `relates` / `duplicates`）の作成・表示・削除 |
| **添付ファイル** | D&D およびファイルピッカーによる取り込み、SHA-256 重複排除、Quick Look サムネイル表示、参照解除および一定猶予（24時間）を超えた孤立ファイルの GC |
| **活動履歴・コメントメモ** | 状態変更等の自動アクティビティログ記録と、ユーザー自身（またはローカル API / CLI）によるメモ／コメントの追加・編集・削除 |

#### ビュー・操作要件（GUI アプリ: `LocalPlan.app`）
| ビュー／機能 | 要件内容 |
|---|---|
| **Kanban ボード** | ステータス列ごとの横並び表示。ドラッグ＆ドロップによる列間移動および列内並び替え。カードにはキー・タイトル・優先度・ラベル・サブタスク進捗等の要約を表示する |
| **Table リスト** | 複数選択、列ソート、列幅調整を備えた一覧ビュー。インライン編集は選択行／編集モードのセルのみ入力部品に切り替える |
| **右インスペクタ（`⌃⌘I`）** | 一覧を見ながら選択中 Issue の各項目・本文・チェックリスト・リンク・添付・活動履歴を素早く編集できるペイン |
| **補助ウィンドウ** | 特定 Issue を独立ウィンドウで開いて集中編集・参照できる機能（`WindowGroup(for:)`） |
| **クイック入力パレット** | ショートカット起動・Enter 即登録の軽量オーバーレイ。最小限の入力で素早く Issue を起票できる |
| **基本絞り込み・検索** | ステータス・優先度・ラベル等による絞り込み、およびタイトル・本文に対する基本検索（Phase 2 で FTS5 全文検索へ強化） |

#### ローカル連携インターフェース要件（Phase 1 コア: `localplan`）
Chatwork / Slack 連携システムや Claude Code 等の同一 Mac 上の別プロセスから、GUI に依存せずローカル操作できることを Phase 1 の必須要件とする。

| 機能 | 要件内容 |
|---|---|
| **JSON CLI（`localplan`）** | GUI 非起動時でも実行可能。`project` / `column` / `issue` の作成・一覧・取得・更新・ステータス列移動・コメント追加を `--json` 入出力で提供し、明確なエラー JSON と終了コードを返す |
| **ローカル HTTP REST API（`localplan serve`）** | `127.0.0.1`（ループバック）限定で待ち受ける JSON REST API。Bearer トークン認証、厳格な `Host` ヘッダ検証、CORS 無効化を備え、Health / Project / Column / Issue / Comment の基本エンドポイントを提供する |
| **二重登録防止（推奨オプション）** | 連携システムからの再送による重複起票を防ぐため、任意の `Idempotency-Key` ヘッダまたは CLI オプションを扱える設計にする |
| **共有データディレクトリ** | GUI は初回にユーザー選択ディレクトリを Security-Scoped Bookmark で保持し、CLI は `--data-dir` / 環境変数 `LOCALPLAN_DATA_DIR` / 設定ファイルで同一ディレクトリを参照する |
| **起動中 GUI へのリアルタイム反映** | CLI / `localplan serve` による書き込み後、起動中の `LocalPlan.app` へ通知（Darwin 通知＋必要に応じファイル監視フォールバック）し、Kanban / Table / Inspector を自動更新する |

#### データ保護要件（Phase 1 必須）
- アプリまたは CLI 起動時にスキーママイグレーションが必要な場合、適用前に必ずタイムスタンプ付きの自動バックアップを作成し、失敗時はロールバックする。

### 3.3 Phase 2: 計画・検索・可搬性・MCP 拡張
- **Timeline / Calendar ビュー**: `Canvas` ベース描画と期日バーのドラッグ調整。
- **FTS5 全文検索**: `tokenize='trigram'` による外部コンテンツ型 FTS5 仮想テーブル（トリガー同期）と、日本語 1〜2 文字クエリ向けの `LIKE` フォールバック。
- **Cycles（期間管理）**: 期間（開始日・終了日）の作成、Issue の割り当て、終了時の未完了 Issue の繰越。
- **Initiatives（横断目標）**: 複数 Issue / 複数プロジェクトを束ねる横断目標の管理。
- **カスタムフィールド**: プロジェクトごとの任意メタデータ項目定義と Issue への値保存。
- **SavedView**: フィルタ条件・ソート・グルーピング・ビュー種別を名前付きで保存・再利用する機能。
- **可搬エクスポート／インポート**:
  - 全リレーション復元用の **JSON フルエクスポート／インポート**（マニフェスト・SHA-256・スキーマバージョン付き）。
  - 人間可読・ロックイン回避用の **Frontmatter 付き Markdown エクスポート**（1 Issue = 1 ファイル + 添付ファイルへの相対リンク）。
- **stdio MCP サーバ（`localplan mcp`）**: Claude Code 等のローカル MCP クライアントから、ネットワークポートを開かずに `stdio` 経由で直接チケット検索・参照・登録・更新ができるツール群を提供する。
- **CLI / HTTP API 拡張**: FTS5 検索・Cycles・カスタムフィールド・エクスポート操作を CLI / REST API にも公開する。

### 3.4 Phase 3: ナレッジ・ローカルイベント連携
- **Docs**: 階層構造を持つローカル Markdown ドキュメント管理、Issue 参照、簡易リビジョン履歴（`document_revision`）。
- **Notes**: 付箋キャンバス形式の自由なメモ領域（`note_board`）。
- **簡易ダッシュボード**: ステータス別件数、Cycles 進捗・バーンアップ等の可視化。
- **Docs 向けローカル連携**: Docs の検索・参照・作成・更新を CLI / HTTP API / MCP に追加する。
- **ローカルイベントストリーム（`localplan watch` 等）**: チケット作成・状態変更等のイベントを外部送信なしでローカル（stdout JSON Lines 等）へ流し、別プロセスが変化を検知できるようにする。

---

## 4. 非対象機能（Non-Goals / 意図的に削る機能）

以下は本プロジェクトの目的（軽量・独立・完全ローカル・外部通信ゼロ）と相反する、または別システムの責務であるため意図的に実装しない。

- **内蔵 LLM / AI 推論機能**: 要約・タスク分解・返信文生成等の AI 処理は、外側の Claude Code 等に委譲する。LocalPlan 本体は軽量なプロジェクト管理コアに専念する。
- **Chatwork / Slack 等の外部 API 直接通信**: 外部チャット・通知サービスとの通信は別システムの責務とし、別システムから LocalPlan のローカル API / CLI を呼び出す構成とする。
- **認証・ID 管理**: パスワード認証、パスキー、OAuth / OIDC、SCIM（`itsaplan` の `auth.ts` / `scim.ts` 相当）。
- **マルチテナント・チーム管理**: ワークスペース、チームメンバー招待、ロール・権限管理（RBAC）。
- **外部通知・Webhook 配信**: SMTP / Resend / MS365 メール、外部 URL への Webhook 送信、Push 通知。
- **外部公開・外部連携**: 公開共有リンク（`share`）、ポータル、テンプレートギャラリー公開、Git forge 連携、初期外部インポートツール。
- **外部インフラ・有償機能**: PostgreSQL / Docker、S3 / RustFS、Pro / Cloud ライセンス、`god` 管理画面。
- **テレメトリ・自動更新**: クラッシュレポート送信、アクセス解析 SDK、Sparkle 等の自動更新フレームワーク。

---

## 5. 非機能要件

### 5.1 パフォーマンス
- 数百〜数千件（ベンチマーク目標: 3,000 件規模）の Issue を保持した状態で、Kanban スクロール・D&D・Table ソート・検索・インスペクタ切替が体感上の引っ掛かりなく動作すること。
- ドラッグ中やパレット入力中など高頻度に変化する UI 状態はローカルに閉じ込め、無関係なビューの再描画を発生させないこと。
- GUI と CLI / `localplan serve` の同時アクセス時も、SQLite WAL + `busy_timeout` + 短時間トランザクションによりロックエラーなく安定動作すること。

### 5.2 セキュリティ・プライバシー
- GUI アプリ（`LocalPlan.app`）は App Sandbox 有効化、`com.apple.security.network.client` / `com.apple.security.network.server` 未付与を厳守する。
- ローカル HTTP API（`localplan serve`）は `127.0.0.1` 限定バインド・Bearer トークン必須・`Host` ヘッダ厳格検証・CORS 無効化を徹底し、LAN やブラウザ経由の不正アクセスを防止する。
- `WKWebView` による外部 URL 通信リスクを避けるため、Markdown プレビュー・添付表示は原則ネイティブ SwiftUI で描画する。
- 保存データのディスク暗号化は FileVault 有効化を運用前提とする。
- 詳細は [docs/security-and-privacy.md](security-and-privacy.md) に従う。

### 5.3 保守性・公開性
- 外部パッケージ依存を最小限に抑えること。
- ドメインロジック、永続化マイグレーション、CLI / HTTP API の認証・検証は UI から分離し、Swift Testing で高速・並列に自動テストできること。
- 公開リポジトリとして、個人の署名情報（`DEVELOPMENT_TEAM`、個人用 Bundle ID 等）や個人固有パス、認証トークンをリポジトリに含めないこと。

---

## 6. MVP（Phase 1）完了基準（受け入れ条件）

Phase 1 が完了したと判断するには、以下のすべてを満たすこと。

### 機能面（GUI）
- [ ] Project・Column・Issue（サブタスク、チェックリスト、ラベル、リンク、添付、活動履歴／メモを含む）の全 CRUD が動作し、再起動後もデータが完全に保持される。
- [ ] Kanban ボードで列間移動・列内並び替えの D&D が期待どおり永続化される。
- [ ] Table リストでソート・複数選択・選択行／セルのインライン編集ができる。
- [ ] 右インスペクタ（`⌃⌘I`）および独立ウィンドウで Issue 詳細を編集でき、一覧と即時同期する。
- [ ] クイック入力パレットをショートカットで起動し、Enter で即座に Issue を作成できる。
- [ ] 添付ファイルの追加（D&D / ピッカー）、重複排除、サムネイル表示、および孤立ファイルの GC が動作する。
- [ ] 起動時の自動バックアップ付きマイグレーション機構と失敗時ロールバックが機能する。

### 機能面（ローカル連携）
- [ ] **GUI アプリ非起動状態**で、JSON CLI（`localplan`）から Project / Column / Issue の登録・一覧・取得・更新・移動・コメント追加ができる。
- [ ] **GUI アプリ非起動状態**で、`localplan serve` の REST API からチケット登録・参照・更新・コメント追加ができる。
- [ ] **GUI アプリ起動状態**で、CLI または `localplan serve` から Issue を作成・更新すると、起動中 GUI の Kanban / Table / Inspector へ自動反映される。

### 品質・テスト面
- [ ] `CoreDomain` / `Storage` / `AppState` / `LocalPlanCLI` のユニットテスト（Swift Testing）および過去スキーマからの前方互換マイグレーションテストがすべてパスする。
- [ ] GUI と CLI の同時書き込み競合テストがパスする。
- [ ] ダミーデータ（3,000 件規模）での描画・スクロール・D&D・基本検索の動作確認を実施し、重大なフレーム落ちがないことを確認する。

### セキュリティ面
- [ ] `LocalPlan.app` に対し `codesign -dvvv --entitlements - <App.app>` で `app-sandbox = true` かつ `network.*` が存在しないことを確認する。
- [ ] [docs/security-and-privacy.md](security-and-privacy.md) の監視手順（`nettop` / `lsof` / LuLu 等）により、`LocalPlan.app` の外部接続・ソケットが完全ゼロであることを確認する。
- [ ] `localplan serve` が `127.0.0.1` のみで LISTEN し、外部接続ゼロであること、および無認証・不正トークン・不正 `Host` ヘッダのリクエストを 401 / 403 で拒否することを確認する。
