# API / CLI / MCP 統合リファレンス

LocalPlan が提供するローカル連携インターフェースの仕様。
機械可読な HTTP 仕様は [openapi.yaml](openapi.yaml)、AI エージェント向け索引は [../llms.txt](../llms.txt) を参照。

---

## 1. 共通仕様

| 項目 | 仕様 |
|---|---|
| 共有データディレクトリ | `--data-dir <path>` → 環境変数 `LOCALPLAN_DATA_DIR` の順で解決 |
| HTTP バインド | `127.0.0.1:<port>` 固定（既定 `47821`）。`0.0.0.0` / `::` は起動時拒否 |
| HTTP 認証 | 全エンドポイントで `Authorization: Bearer <token>` 必須（`<DATA_DIR>/serve.token`、`0600`、または `LOCALPLAN_API_TOKEN`） |
| HTTP `Host` 検証 | `127.0.0.1:<port>` または `localhost:<port>` のみ許可（以外は `403`） |
| HTTP `Content-Type` | `POST` / `PATCH` は `application/json` 必須（以外は `415`） |
| HTTP ボディ上限 / CORS | 1 MB 上限（`413`）、CORS ヘッダ非出力 |
| 日時形式 | 出力は ISO-8601 UTC。入力は ISO-8601 または `YYYY-MM-DD` |
| `priority` | 出力 JSON は整数 `0..4`（`0`=none, `1`=low, `2`=medium, `3`=high, `4`=urgent）。入力は文字列または数値文字列を受理 |
| `Issue` キー | レスポンス JSON は `projectKey` と `number` を保持（`<projectKey>-<number>` は計算プロパティ）。パス／入力の `idOrKey` は UUID と `LP-1` 形式のどちらでも可 |
| 全文検索 | 3 文字以上は FTS5（`tokenize='trigram'`）、2 文字以下は `LIKE` フォールバック |
| エラー JSON | `{"error":{"code":"...","message":"..."}}` |
| CLI 終了コード | `0`: 成功 / `2`: 引数・入力不正 / `3`: 未検出 / `4`: 競合・冪等性衝突 / `5`: DB・内部エラー |

---

## 2. フェッチ・同期システム設計パターン

### Inbound（外部サービス → LocalPlan）

Chatwork / Slack 等から定期的に取得してチケット化する際は、**`Idempotency-Key` を必須で付与**する。

- キー命名例: `chatwork:<room_id>:<message_id>`、`slack:<channel_id>:<ts>`
- `POST /v1/issues`（または CLI `--idempotency-key` / MCP `idempotency_key`）で再送されても二重起票されない。
  - 新規作成: HTTP `201`、`{"issue": {...}, "deduplicated": false}`
  - 既存ヒット: HTTP `200`、`{"issue": {...}, "deduplicated": true}`

### Outbound（LocalPlan → 外部サービス）

`workspace_event` の連番 `seq` をカーソルとして永続化し、`seq > last_seq` で差分取得する。

| 方式 | 向いている用途 |
|---|---|
| `localplan watch --since <seq>` | 常駐プロセスからリアルタイムに JSON Lines を購読したい場合（Darwin 通知＋ポーリング併用） |
| `GET /v1/events?since=<seq>&project=<KEY>` | cron / バッチ / HTTP クライアントからポーリングしたい場合 |

---

## 3. HTTP REST API（`localplan serve`）

詳細スキーマは [openapi.yaml](openapi.yaml) を参照。

| Method | Path | 用途 |
|---|---|---|
| `GET` | `/v1/health` | 死活確認・DB 状態 |
| `GET` | `/v1/projects` | プロジェクト一覧（`?include_archived=true`） |
| `POST` | `/v1/projects` | プロジェクト作成 |
| `GET` | `/v1/projects/:key/columns` | ステータス列一覧 |
| `GET` | `/v1/projects/:key/cycles` | Cycle 一覧 |
| `POST` | `/v1/projects/:key/cycles` | Cycle 作成 |
| `POST` | `/v1/cycles/:id/rollover` | 未完了・未アーカイブ Issue の繰越 |
| `GET` | `/v1/initiatives` | Initiative 一覧 |
| `POST` | `/v1/initiatives` | Initiative 作成 |
| `GET` | `/v1/projects/:key/custom-fields` | カスタムフィールド一覧 |
| `POST` | `/v1/projects/:key/custom-fields` | カスタムフィールド作成 |
| `GET` | `/v1/issues` | Issue 一覧・検索（`project`, `column`, `priority`, `label`, `cycle`, `initiative`, `q`, `include_archived`, `limit`, `offset`） |
| `POST` | `/v1/issues` | Issue 作成（`Idempotency-Key` 対応） |
| `GET` | `/v1/issues/:idOrKey` | Issue 詳細取得 |
| `PATCH` | `/v1/issues/:idOrKey` | Issue 更新・列移動・日付/Cycle/Initiative クリア |
| `POST` | `/v1/issues/:idOrKey/comments` | コメント追加 |
| `GET` | `/v1/projects/:key/docs` | Doc 一覧・検索（`?q=`） |
| `POST` | `/v1/projects/:key/docs` | Doc 作成 |
| `GET` | `/v1/docs/:id` | Doc 詳細（リビジョン・リンク Issue 含む） |
| `PATCH` | `/v1/docs/:id` | Doc 更新（変更前の内容をリビジョン保存） |
| `DELETE` | `/v1/docs/:id` | Doc 削除 |
| `POST` | `/v1/docs/:id/issues` | Doc と Issue のリンク追加（`{"issue":"LP-1"}`） |
| `DELETE` | `/v1/docs/:id/issues/:issueIdOrKey` | Doc と Issue のリンク解除 |
| `GET` | `/v1/events` | イベント一覧（`since`, `project`, `event`, `limit`） |

### 代表例（冪等 Issue 作成）

```bash
TOKEN=$(cat "$LOCALPLAN_DATA_DIR/serve.token")
curl -sS -X POST http://127.0.0.1:47821/v1/issues \
  -H "Authorization: Bearer $TOKEN" \
  -H "Content-Type: application/json" \
  -H "Idempotency-Key: chatwork:12345:98765" \
  -d '{"project":"LP","title":"返信確認","priority":"high","labels":["chatwork"]}'
```

---

## 4. JSON CLI（`localplan`）

`--json` を付けると stdout に構造化 JSON のみ出力する。全サブコマンドで `--data-dir <path>` を指定可能。

| コマンド | 主なオプション |
|---|---|
| `status` | `[--json]` |
| `project list` | `[--include-archived] [--json]` |
| `project create` | `--key <KEY> --name <NAME> [--description <TEXT>] [--json]` |
| `column list` | `--project <KEY\|ID> [--json]` |
| `issue list` | `[--project] [--column] [--priority] [--label] [--cycle] [--initiative] [--query] [--include-archived] [--json]` |
| `issue get <KEY\|ID>` | `[--json]` |
| `issue create` | `--project <KEY\|ID> --title <TITLE> [--body] [--column] [--priority] [--start] [--due] [--cycle] [--initiative] [--label ...] [--parent] [--idempotency-key] [--json]` |
| `issue update <KEY\|ID>` | `[--title] [--body] [--column] [--priority] [--start\|--clear-start] [--due\|--clear-due] [--cycle\|--clear-cycle] [--initiative\|--clear-initiative] [--json]` |
| `issue move <KEY\|ID>` | `--column <COL> [--json]` |
| `issue comment add <KEY\|ID>` | `--body <MD> [--json]` |
| `cycle list` | `--project <KEY\|ID> [--json]` |
| `cycle create` | `--project <KEY\|ID> --name <NAME> --start <DATE> --end <DATE> [--status] [--json]` |
| `cycle rollover` | `--from <ID> --to <ID> [--json]` |
| `initiative list` | `[--json]` |
| `initiative create` | `--name <NAME> [--target <DATE>] [--status] [--json]` |
| `doc list` | `--project <KEY\|ID> [--query <Q>] [--json]` |
| `doc get <DOC_ID>` | `[--json]` |
| `doc create` | `--project <KEY\|ID> --title <TITLE> [--body] [--parent] [--json]` |
| `doc update <DOC_ID>` | `[--title] [--body] [--parent\|--clear-parent] [--json]` |
| `doc delete <DOC_ID>` | `[--json]` |
| `doc link <DOC_ID>` | `--issue <KEY\|ID> [--json]` |
| `doc unlink <DOC_ID>` | `--issue <KEY\|ID> [--json]` |
| `event list` | `[--since <SEQ>] [--project <KEY\|ID>] [--event <TYPE>...] [--limit <N>] [--json]` |
| `export json` | `--output <DIR> [--json]` |
| `export markdown` | `--output <DIR> [--project <KEY\|ID>] [--json]` |
| `import json` | `--input <DIR> [--json]` |
| `watch` | `[--since <SEQ> \| --from-start] [--project <KEY\|ID>] [--event <TYPE>...] [--once] [--poll-ms <MS>]` |
| `mcp` | `[--data-dir <path>]` |
| `serve` | `[--data-dir <path>] [--port <PORT>] [--host 127.0.0.1]` |

---

## 5. MCP サーバ（`localplan mcp`）

stdio 上の JSON-RPC 2.0（`protocolVersion: "2024-11-05"`）。ネットワークポートは開かない。
対応メソッド: `initialize`, `notifications/initialized`, `ping`, `tools/list`, `tools/call`。

| ツール名 | 必須引数 | 用途 |
|---|---|---|
| `list_projects` | なし | プロジェクト一覧 |
| `list_columns` | `project` | ステータス列一覧 |
| `search_issues` | なし | Issue 検索・フィルタ |
| `get_issue` | `id_or_key` | Issue 詳細取得 |
| `create_issue` | `project`, `title` | Issue 作成（`idempotency_key` 対応） |
| `update_issue` | `id_or_key` | Issue 更新 |
| `move_issue` | `id_or_key`, `column` | Issue 列移動 |
| `add_issue_comment` | `id_or_key`, `body_markdown` | コメント追加 |
| `list_cycles` | `project` | Cycle 一覧 |
| `create_cycle` | `project`, `name`, `start_date`, `end_date` | Cycle 作成 |
| `rollover_cycle` | `from_cycle_id`, `to_cycle_id` | Cycle 繰越 |
| `list_initiatives` | なし | Initiative 一覧 |
| `list_docs` | `project` | Doc 一覧・検索 |
| `get_doc` | `id` | Doc 詳細取得 |
| `create_doc` | `project`, `title` | Doc 作成 |
| `update_doc` | `id` | Doc 更新 |

---

## 6. イベントストリーム（`localplan watch`）

1 イベント 1 行のコンパクト JSON Lines を stdout へ出力する。

```json
{"createdAt":"2026-12-20T14:41:41Z","entityID":"...","entityType":"issue","eventType":"issue.created","payloadJSON":"{\"columnId\":\"...\",\"key\":\"LP-1\",\"title\":\"設計確認\"}","projectID":"...","seq":2}
```

### `eventType` 一覧

- `project.created`
- `issue.created`, `issue.updated`, `issue.moved`, `issue.deleted`
- `comment.created`
- `cycle.created`, `cycle.rollover`
- `document.created`, `document.updated`, `document.deleted`
- `note_board.created`, `note_board.updated`, `note_board.deleted`
