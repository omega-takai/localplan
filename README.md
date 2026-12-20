# LocalPlan

ローカル完結型の macOS 26+ SwiftUI プロジェクト管理アプリと、同じ SQLite DB を共有するヘッドレス CLI（`localplan`）。

## 要件

- macOS 26.0+（Apple Silicon）
- ソースからビルドする場合のみ: Xcode / Swift 6.2+

## インストール

### Releases からインストール（ビルド不要）

GitHub Releases から以下をダウンロードして配置します。

- `LocalPlan-<version>-macos-arm64-adhoc.zip`: 解凍して `LocalPlan.app` を `/Applications` へ移動します。ad-hoc 署名（未公証）のため、初回起動前に検疫属性を解除します。

```bash
xattr -dr com.apple.quarantine /Applications/LocalPlan.app
```

- `localplan-<version>-macos-arm64.tar.gz`: 解凍して `localplan` を `PATH` の通った場所へ配置します。

```bash
tar -xzf localplan-<version>-macos-arm64.tar.gz
install -m 755 localplan ~/.local/bin/localplan
```

### ソースからビルド

```bash
git clone <repository-url>
cd localplan

# GUI（Xcode で Apple Development 署名ビルド）
cp Local.xcconfig.template Local.xcconfig
# Local.xcconfig に DEVELOPMENT_TEAM と PRODUCT_BUNDLE_IDENTIFIER を設定
open LocalPlan.xcodeproj

# CLI / テスト
swift test --package-path Packages/LocalPlanKit
swift build -c release --package-path Packages/LocalPlanKit --product localplan
install -m 755 Packages/LocalPlanKit/.build/release/localplan ~/.local/bin/localplan
```

## 使い方

### 1. データフォルダの設定

GUI と CLI は同じフォルダ内の `localplan.sqlite` を共有します。

```bash
mkdir -p ~/LocalPlanData
export LOCALPLAN_DATA_DIR=~/LocalPlanData
```

`LocalPlan.app` を起動し、初回画面で `~/LocalPlanData` を選択します。CLI では環境変数 `LOCALPLAN_DATA_DIR` または各コマンドの `--data-dir <path>` で指定します。

### 2. GUI（`LocalPlan.app`）

- サイドバーの `+` でプロジェクトを作成します。
- `⌘K` でクイック入力を開き、Issue を登録します。
- `⌘1`〜`⌘7` でビューを切り替えます（Kanban / Table / Timeline / Calendar / Docs / Notes / Dashboard）。
- `⌃⌘I` で右インスペクタを開閉します。

### 3. CLI（`localplan`）

```bash
# DB 状態確認
localplan status --json

# Project / Issue / Doc 操作
localplan project create --key LP --name "LocalPlan" --json
localplan issue create --project LP --title "設計確認" --priority high --json
localplan issue list --project LP --query "設計" --json
localplan doc create --project LP --title "仕様メモ" --body "Markdown 本文" --json

# エクスポート / インポート
localplan export json --output ./backup
localplan export markdown --output ./md-export --project LP
localplan import json --input ./backup
```

### 4. ローカル HTTP API（`localplan serve`）

`127.0.0.1` のみで待ち受けます。初回起動時に `$LOCALPLAN_DATA_DIR/serve.token`（権限 `0600`）が自動生成されます。

```bash
localplan serve --port 47821
```

別ターミナルから呼び出す例:

```bash
TOKEN=$(cat "$LOCALPLAN_DATA_DIR/serve.token")
curl -sS -X POST http://127.0.0.1:47821/v1/issues \
  -H "Authorization: Bearer $TOKEN" \
  -H "Content-Type: application/json" \
  -d '{"project":"LP","title":"API経由タスク","priority":"medium"}'
```

### 5. MCP（Claude Code 等）

MCP クライアントの設定に以下を追加します（stdio JSON-RPC、16 ツール）。

```json
{
  "mcpServers": {
    "localplan": {
      "command": "localplan",
      "args": ["mcp", "--data-dir", "/Users/<you>/LocalPlanData"]
    }
  }
}
```

### 6. イベント購読（`localplan watch`）

Issue や Doc の変更イベントを stdout へ JSON Lines 形式で出力します。

```bash
localplan watch --project LP
```

過去のイベントから一度だけ出力する場合は `--from-start --once` を付けます。

## 主な仕様

- App Sandbox 有効、`com.apple.security.network.client` / `com.apple.security.network.server` 未付与、`WKWebView` 不使用
- GRDB.swift（SQLite + WAL + `PRAGMA foreign_keys = ON` + `busy_timeout = 5000`）
- FTS5 全文検索（`tokenize='trigram'`、2 文字以下は `LIKE` フォールバック）
- 添付ファイルの SHA-256 重複排除・孤立ファイル GC
- マイグレーション前の自動バックアップ
- CLI / API からの書き込みを起動中 GUI へ自動反映（Darwin 通知 + ファイル監視）

## CI / Release

- `.github/workflows/ci.yml`: `main` への push / PR でテスト、CLI スモークテスト、Debug ビルド、Entitlements・衛生チェックを実行します。
- `.github/workflows/release.yml`: `v*` タグの push で Release ビルドを行い、CLI `tar.gz`、ad-hoc 署名 GUI `zip`、`SHA256SUMS.txt` を GitHub Release に添付します。

## ドキュメント

- [llms.txt](llms.txt)
- [docs/api-reference.md](docs/api-reference.md)
- [docs/openapi.yaml](docs/openapi.yaml)
- [docs/building-with-xcode.md](docs/building-with-xcode.md)
- [docs/requirements.md](docs/requirements.md)
- [docs/architecture.md](docs/architecture.md)
- [docs/security-and-privacy.md](docs/security-and-privacy.md)
- [docs/roadmap.md](docs/roadmap.md)

## 参考

- [croffasia/itsaplan](https://github.com/croffasia/itsaplan)
