# LocalPlan

ローカル完結型の macOS 26+ SwiftUI プロジェクト管理アプリと、同じ SQLite DB を共有するヘッドレス CLI（`localplan`）。

## 機能

- **GUI（`LocalPlan.app`）**
  - ビュー: Kanban / Table / Timeline / Calendar / Docs / Notes / Dashboard（`⌘1`〜`⌘7`）
  - 編集: 右インスペクタ（`⌃⌘I`）、独立詳細ウィンドウ、クイック入力（`⌘K`）
  - 計画・整理: Cycles（未完了繰越）、Initiatives、カスタムフィールド、Saved Views
  - ナレッジ: 階層 Markdown ドキュメント（リビジョン履歴・Issue リンク）、付箋キャンバス
  - サンドボックス: App Sandbox 有効、`network.client` / `network.server` 未付与、`WKWebView` 不使用
- **永続化（`GRDB.swift`）**
  - SQLite + WAL + `PRAGMA foreign_keys = ON` + `busy_timeout = 5000`
  - FTS5 全文検索（`tokenize='trigram'` + 2 文字以下 `LIKE` フォールバック）
  - 添付ファイルの SHA-256 重複排除・孤立ファイル GC
  - マイグレーション前の自動バックアップ
  - JSON フルバックアップ／復元、Frontmatter 付き Markdown エクスポート
- **ローカル連携（`localplan` CLI）**
  - JSON CLI: `project` / `column` / `issue` / `cycle` / `initiative` / `doc` / `event` / `export` / `import`
  - HTTP REST API: `localplan serve`（`127.0.0.1` 限定、Bearer トークン認証、`Host` 検証、CORS 無効）
  - MCP サーバ: `localplan mcp`（stdio JSON-RPC、16 ツール）
  - イベントストリーム: `localplan watch`（stdout JSON Lines）
  - CLI / API からの更新は起動中 GUI へ自動反映（Darwin 通知 + ファイル監視）

## 要件

- macOS 26.0+
- Xcode / Swift 6.2+

## ビルド・テスト

### GUI アプリ

```bash
cp Local.xcconfig.template Local.xcconfig
# Local.xcconfig に DEVELOPMENT_TEAM と PRODUCT_BUNDLE_IDENTIFIER を設定
open LocalPlan.xcodeproj
```

Xcode から `Apple Development` 署名でビルド・実行します。

### CLI / テスト

```bash
swift test --package-path Packages/LocalPlanKit
swift build -c release --package-path Packages/LocalPlanKit --product localplan
```

生成バイナリ: `Packages/LocalPlanKit/.build/release/localplan`

## CLI 使用例

```bash
# DB 状態確認
localplan status --data-dir ~/LocalPlanData --json

# Project / Issue / Doc
localplan project create --key LP --name "LocalPlan" --data-dir ~/LocalPlanData --json
localplan issue create --project LP --title "設計確認" --priority high --data-dir ~/LocalPlanData --json
localplan doc create --project LP --title "仕様メモ" --body "Markdown 本文" --data-dir ~/LocalPlanData --json

# ローカル HTTP REST API
localplan serve --data-dir ~/LocalPlanData --port 47821

# stdio MCP サーバ
localplan mcp --data-dir ~/LocalPlanData

# イベントストリーム（JSON Lines）
localplan watch --data-dir ~/LocalPlanData --from-start --once

# エクスポート / インポート
localplan export json --output ./backup --data-dir ~/LocalPlanData
localplan export markdown --output ./md-export --project LP --data-dir ~/LocalPlanData
localplan import json --input ./backup --data-dir ~/LocalPlanData
```

## CI / Release

- `.github/workflows/ci.yml`: `main` への push / PR でテスト、CLI スモークテスト、Debug ビルド、Entitlements・衛生チェックを実行します。
- `.github/workflows/release.yml`: `v*` タグの push で Release ビルドを行い、`localplan-<version>-macos-arm64.tar.gz`、`LocalPlan-<version>-macos-arm64-adhoc.zip`（ad-hoc 署名・未公証）、`SHA256SUMS.txt` を GitHub Release に添付します。

## ドキュメント

- [docs/requirements.md](docs/requirements.md)
- [docs/architecture.md](docs/architecture.md)
- [docs/security-and-privacy.md](docs/security-and-privacy.md)
- [docs/roadmap.md](docs/roadmap.md)

## 参考

- [croffasia/itsaplan](https://github.com/croffasia/itsaplan)
