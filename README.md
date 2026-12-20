# LocalPlan

**外部サーバー不要・独立した完全ローカル向け macOS 26+ プロジェクト管理アプリ（＋ローカル連携 CLI / HTTP API / 将来 MCP）**

LocalPlan は OSS のプロジェクト管理ツール [croffasia/itsaplan](https://github.com/croffasia/itsaplan) から着想を得て、認証・マルチテナント・外部通知・コンテナ基盤（PostgreSQL / RustFS 等）を全面削減し、個人開発・社外秘データのローカル管理向けに再設計している SwiftUI アプリケーションです。

AI 機能は内蔵せず、Chatwork / Slack 連携システムや Claude Code などの外部プロセスが **GUI を介さずローカルでチケット登録・参照・更新できるインターフェース**（JSON CLI / `localplan serve` / 将来 `localplan mcp`）を提供する疎結合アーキテクチャを採ります。

> **現在のステータス:** Phase 0〜3 実装完了（手動 UI 操作・Instruments 計測・実 MCP クライアント接続確認待ち）

---

## 主な特徴

- **完全ローカル・外部送信ゼロの独立コア**
  - GUI アプリ（`LocalPlan.app`）は App Sandbox を有効化し、`com.apple.security.network.client` / `com.apple.security.network.server` をともに **完全未付与** とします。
  - テレメトリ、自動更新（Sparkle 等）、クラッシュレポート SDK を一切採用しません。
  - Chatwork / Slack や会社管理の Claude Code 等の外部サービスとの通信は別システム側に責務分離し、LocalPlan 本体は外部サーバーや Docker コンテナなしで独立動作します。
- **ローカル連携インターフェース（CLI / ローカル HTTP API / 将来 MCP）**
  - GUI アプリとヘッドレス CLI バイナリ（`localplan`）でコアロジック（`CoreDomain` / `Storage`）と共有 SQLite WAL データベースを共有します。
  - **GUI を閉じていても**、同一 Mac 上の別システムから JSON CLI・ローカル HTTP REST API（`localplan serve`：`127.0.0.1` 限定＋Bearer トークン認証）・stdio MCP サーバ（Phase 2: `localplan mcp`）経由でチケットの登録・参照・更新が可能です。
  - CLI / HTTP API からの書き込みは起動中の `LocalPlan.app` へ自動反映します。
- **macOS 26+ ネイティブ SwiftUI**
  - `@Observable` + `@MainActor` の軽量単方向 Store と `Observations` を活用し、大型状態管理フレームワーク（TCA 等）に依存しないシンプルな構成にします。
  - `NavigationSplitView` + `.inspector` + `Table` / `LazyHStack`・`LazyVStack` / `Canvas` による高速・軽量な UI を目指します。
- **単一 SQLite + FTS5 全文検索**
  - 永続化層は **GRDB.swift**（SQLite + WAL + `PRAGMA foreign_keys = ON` + `busy_timeout` + FTS5）を基本依存として採用予定です。
  - 添付ファイルは共有データディレクトリ配下に SHA-256 コンテンツアドレス形式で不変保存・重複排除します。

---

## 現在のロードマップ

| フェーズ | 概要 | 状態 |
|---|---|---|
| **Phase 0** | 要件・設計ドキュメント整備、Xcode + ローカル SwiftPM 分割（`LocalPlanCLI` 雛形含む）、App Sandbox、共有データディレクトリ基盤、GRDB 接続、Swift Testing 基盤 | **完了** |
| **Phase 1（MVP）** | Project / Column / Issue CRUD、Kanban・Table・右インスペクタ・クイック入力、添付 SHA-256 管理、自動バックアップ移行、**JSON CLI & `localplan serve`（`127.0.0.1` REST API）**、GUI リアルタイム反映、セキュリティ実機検証 | **実装完了（手動確認待ち）** |
| **Phase 2** | Timeline / Calendar（`Canvas`）、FTS5 全文検索（`trigram` + `LIKE` フォールバック）、Cycles / Initiatives / カスタムフィールド / SavedView、JSON & Markdown エクスポート、**`localplan mcp`（stdio MCP サーバ）** | **実装完了（手動確認待ち）** |
| **Phase 3** | ローカル Docs（階層・リビジョン・Issue リンク・FTS5 検索）、Notes キャンバス、簡易ダッシュボード、Docs 向け CLI / API / MCP 操作、ローカルイベントストリーム（`localplan watch`） | **実装完了（手動確認待ち）** |

詳細は [docs/roadmap.md](docs/roadmap.md) を参照してください。

---

## 動作・ビルド要件（想定）

- **最小対応 OS:** macOS 26.0 以上（Apple Silicon Mac 推奨）
- **ビルドツール:** Xcode / Swift 6 系（Swift Testing 利用）
- **開発・検証済みローカル環境（2026-12-20 確認）:**
  - macOS 27.2.1 (Build 26B131, arm64)
  - Xcode 27.3
  - Apple Swift 6.4.4
  - SQLite 3.54.0（`ENABLE_FTS5` 有効を確認済み）

---

## CLI / ローカル連携コマンド例

```bash
# ステータス確認
localplan status --data-dir ~/LocalPlanData --json

# Project / Issue / Doc 操作
localplan project create --key LP --name "LocalPlan" --data-dir ~/LocalPlanData --json
localplan issue create --project LP --title "設計確認" --priority high --data-dir ~/LocalPlanData --json
localplan doc create --project LP --title "設計メモ" --body "ローカル Markdown" --data-dir ~/LocalPlanData --json

# ローカル HTTP REST API（127.0.0.1 固定・Bearer トークン必須）
localplan serve --data-dir ~/LocalPlanData --port 47821

# stdio MCP サーバ（16 ツール）
localplan mcp --data-dir ~/LocalPlanData

# ローカルイベントストリーム（JSON Lines）
localplan watch --data-dir ~/LocalPlanData --from-start --once
```

---

## CI / CD（GitHub Actions）

GitHub Actions（`macos-26` ランナー）にて、Secrets 不要で動作する CI / Release ワークフローを同梱しています。

- **CI（`.github/workflows/ci.yml`）**: `main` への push / PR で `swift test`、`localplan` CLI スモークテスト（`status` / `watch` / `mcp`）、`LocalPlan.app` Debug ビルド、および `scripts/verify-security-and-hygiene.sh`（Entitlements の `network.*` 不在・`WKWebView` 不使用・CLI の UI 非依存・リポジトリ衛生チェック）を実行します。
- **Release（`.github/workflows/release.yml`）**: `v*` タグの push（例: `git tag v0.1.0 && git push origin v0.1.0`）または手動実行で、以下を生成・検証し GitHub Release（タグ実行時）へ自動添付します。
  - `localplan-<version>-macos-arm64.tar.gz`（Release ビルド CLI バイナリ）
  - `LocalPlan-<version>-macos-arm64-adhoc.zip`（ad-hoc 署名済み GUI アプリ・未公証）
  - `SHA256SUMS.txt`（チェックサム）

> 日常利用で macOS TCC 権限の再確認を避けたい場合は、配布 zip ではなく以下の `Local.xcconfig` 手順で **`Apple Development`** 署名ビルドを行うことを推奨します。

---

## 利用・ビルド方針（個人向け OSS）

本リポジトリは作者個人の利用を主目的として開発し、「使いたい人はどうぞ」というスタンスで公開するオープンソースプロジェクトです。公式の公証済みバイナリ配布（`Developer ID` 署名＋Notarization）は現時点で予定していません。

ご自身でビルドして利用する場合は、個人の署名情報（`DEVELOPMENT_TEAM` やカスタム Bundle ID）を Git に含めないよう、`Local.xcconfig` を用いたローカル設定方式を採用する予定です（Phase 0 のプロジェクト土台作成時に `Local.xcconfig.template` を追加します）。

想定手順（Phase 0 実装後）:
1. `Local.xcconfig.template` を `Local.xcconfig` にコピーする（`Local.xcconfig` は `.gitignore` 対象）。
2. ご自身の `DEVELOPMENT_TEAM` およびユニークな `PRODUCT_BUNDLE_IDENTIFIER` を設定する。
3. Xcode で **`Apple Development`** 署名を用いてビルド・実行する（`Ad-hoc` 署名は再ビルドごとに TCC 権限の再確認が発生するため非推奨）。
4. ビルドした `LocalPlan.app` および `localplan serve` に対し、[docs/security-and-privacy.md](docs/security-and-privacy.md) のチェックリストで外部通信ゼロ・ループバック限定バインド・認証拒否を確認する。

---

## ドキュメント一覧

| ドキュメント | 内容 |
|---|---|
| [docs/requirements.md](docs/requirements.md) | 目的・背景、確定した設計判断、フェーズ別機能要件（CLI / HTTP API / MCP 含む）、非対象機能、非機能要件、MVP 完了基準 |
| [docs/architecture.md](docs/architecture.md) | SwiftUI アーキテクチャ、GUI + CLI コア共有構成、GRDB/SQLite データモデル・ER 図、FTS5・添付管理、JSON CLI / `localplan serve` / stdio MCP / GUI リアルタイム同期設計 |
| [docs/security-and-privacy.md](docs/security-and-privacy.md) | GUI App Sandbox / Entitlements 設計、ローカル HTTP API 防御（`127.0.0.1` 限定・Bearer トークン・`Host` 検証）、外部漏洩経路排除、実機検証手順 |
| [docs/roadmap.md](docs/roadmap.md) | Phase 0〜3 の実装計画、タスク・成果物・完了条件、リスク・未検証事項トラッキング |

---

## 謝辞・免責

- 本プロジェクトのデータモデルおよび機能構成の設計にあたり、[croffasia/itsaplan](https://github.com/croffasia/itsaplan) を参考にしました。
- 本ソフトウェアおよびドキュメントは個人利用を目的としてそのまま（AS-IS）公開しています。業務利用・社外秘データの保管にあたっては、必ずご自身で FileVault の有効化および外部通信ゼロ・ローカル API 認証の検証を行ってください。
