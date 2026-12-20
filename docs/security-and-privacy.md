# セキュリティ・プライバシー設計および検証ガイド

作成日: 2026-12-20  
改訂日: 2026-12-20（内蔵 LLM 記述削除・ローカル HTTP API `localplan serve` および共有データディレクトリの防御と検証手順を追加）  
対象プロジェクト: LocalPlan（macOS 26+ 専用）  
関連資料: [要件定義書](requirements.md) / [アーキテクチャ設計書](architecture.md) / [ロードマップ](roadmap.md)

---

## 1. セキュリティ原則と脅威モデル

LocalPlan は **社外秘データ・個人タスクを外部へ一切送信しないこと**、および **ローカル連携インターフェース経由の不正アクセスを防ぐこと** を最優先要件とする。

| 対象 | 想定リスク | 対策方針 |
|---|---|---|
| `LocalPlan.app`（GUI） | アプリ本体や依存ライブラリによる意図しない外部送信 | App Sandbox 有効化＋`network.client` / `network.server` 完全未付与により OS レベルで遮断 |
| `LocalPlan.app`（GUI） | `WKWebView` 等の別 XPC プロセス経由での通信漏れ | Markdown・添付表示を原則ネイティブ SwiftUI 描画とし、`WKWebView` を排除 |
| `localplan serve`（HTTP API） | 同一 Mac 上の不正スクリプト等からの無認証アクセス | ランダム Bearer トークン必須（`0600` ファイル管理または環境変数） |
| `localplan serve`（HTTP API） | ブラウザ経由の CSRF / DNS Rebinding 攻撃 | `127.0.0.1` 限定バインド、`Host` ヘッダ厳格検証（`127.0.0.1:<port>` / `localhost:<port>` のみ許可）、CORS ヘッダ非返却、`Content-Type: application/json` 強制 |
| `localplan serve`（HTTP API） | LAN / 外部ネットワークへの誤公開 | `0.0.0.0` / `::` バインドを仕様・実装レベルで禁止し、起動時・検証時に確認 |
| 共有データディレクトリ | ローカル他ユーザー・プロセスによる DB / トークン閲覧 | ユーザーホーム配下の所有者限定パーミッション（ディレクトリ `0700`、DB / トークン `0600`）＋ FileVault |
| 物理環境 | PC 紛失・盗難・物理アクセスによるデータ流出 | FileVault（AES-XTS + Secure Enclave）有効化を運用前提とする |
| 永続化・更新 | 稼働中 DB コピーやマイグレーション失敗によるデータ破損 | SQLite Online Backup API による自動スナップショット＋ロールバック |
| 公開リポジトリ | 個人署名情報・API トークン・ローカルデータの誤コミット | `Local.xcconfig` や `*.sqlite` / `*.token` の `.gitignore` 徹底、テストデータへのダミーデータ使用 |

---

## 2. コンポーネント別の権限・ネットワーク境界

### 2.1 `LocalPlan.app`（GUI アプリ）の App Sandbox / Entitlements

#### 付与する Entitlements（最小権限）
| Entitlement キー | 値 | 付与理由 |
|---|---|---|
| `com.apple.security.app-sandbox` | `true` | OS レベルのサンドボックス隔離を有効化するため |
| `com.apple.security.files.user-selected.read-write` | `true` | 共有データディレクトリ、添付ファイル、および JSON / Markdown エクスポートのユーザー選択アクセス用 |
| `com.apple.security.files.bookmarks.app-scope` | `true` | App Sandbox 下でユーザー選択した共有データディレクトリの Security-Scoped Bookmark をアプリ再起動後も保持するため |

#### 意図的に付与しない Entitlements
| Entitlement キー | 状態 | 理由 |
|---|---|---|
| `com.apple.security.network.client` | **未付与（NO）** | 外部サーバーへの送信通信（および localhost `127.0.0.1` 接続）を OS レベルで遮断するため |
| `com.apple.security.network.server` | **未付与（NO）** | 外部・ローカルからの受信待ち受けを OS レベルで遮断するため |
| 各種テンポラリ例外（`temporary-exception.*`） | **未付与** | サンドボックス回避経路を作らないため |

### 2.2 `localplan` / `localplan serve` / `localplan mcp`（CLI バイナリ）
- GUI アプリとは **別バイナリ** として責務分離することで、GUI アプリに `network.server` 権限を持たせずにローカル REST API を提供する。
- `localplan` バイナリには **外部への発信通信コード（HTTP クライアント等）を一切含めない**。
- `localplan serve` が開くソケットは **`127.0.0.1`（IPv4 ループバック）の待ち受けソケットのみ** に限定する。
- `localplan` 単体コマンドおよび Phase 2 の `localplan mcp`（stdio）はネットワークソケットを一切開かない。

### 2.3 将来ヘルパー／CLI をアプリへ同梱する場合の制約
現時点で `LocalPlan.app` 内部に補助プロセスを同梱する予定はない。将来やむを得ず同梱する場合は、そのプロセスに対しても `com.apple.security.app-sandbox` と `com.apple.security.inherit` のみを付与し、追加のネットワーク権限を持たせない。

---

## 3. サンドボックス外の漏洩経路排除

1. **外部 SDK・自動更新の全面禁止**
   - Sparkle 等の自動更新フレームワーク、クラッシュレポート送信 SDK、解析（Analytics / Telemetry）ライブラリ、ネットワーククライアントを内包するサードパーティ製パッケージは採用しない。
2. **`WKWebView` のネットワーク分離トラップ回避**
   - `WKWebView` は別 XPC プロセス（`com.apple.WebKit.Networking`）で通信するため、本体アプリに `network.client` が無くても外部 URL を読み込み得る。
   - したがって Markdown プレビューや添付表示は **原則ネイティブ SwiftUI**（`AttributedString`、画像デコーダ、`QLThumbnailGenerator` 等）で描画する。
   - 万一将来やむを得ず `WKWebView` を採用する場合は、`WKContentRuleListStore`・厳格な CSP・ナビゲーション委譲で外部 URL 読み込みを全拒否する実装と再検証を必須とする。
3. **外部アプリ委譲（`NSWorkspace.open` 等）の制御**
   - Markdown 内の外部リンクなどを既定ブラウザや外部アプリで開く場合は、自動実行をせず **ユーザーの明示的クリック操作のみ** を契機とする。
4. **別システムとの責務分離**
   - Chatwork / Slack 等の外部 API トークン・認証情報は LocalPlan のデータディレクトリや設定には保存しない。外部通信を伴う連携ロジックはすべて別システム側で管理する。

---

## 4. ローカルデータ保護

- **保存場所・パーミッション**:
  - 共有データディレクトリ（`<DATA_DIR>`）は所有者限定（`0700`）、データベースファイルおよび `serve.token` は `0600` を徹底する。
  - サムネイルキャッシュは `LocalPlan.app` の `<Caches>/<bundle-id>/thumbnails/` 配下（再生成可能データのみ）に限定する。
- **ディスク暗号化（運用前提）**:
  - macOS の **FileVault**（AES-XTS、Apple Silicon Mac では Secure Enclave による鍵保護）の有効化を必須の運用前提とする。
- **将来の追加暗号化オプション**:
  - 要件に応じて、CryptoKit（AES-GCM）と Data Protection Keychain（`kSecUseDataProtectionKeychain: true` / `kSecAttrAccessibleWhenUnlocked`）による添付・フィールド暗号化、または SQLCipher 等の導入を検討できる余地を残す。

---

## 5. 実機検証手順（チェックリスト）

Phase 1 完了時およびメジャー変更時には、GUI アプリと `localplan serve` の双方に対して以下を実機検証する。

### 5.1 `LocalPlan.app`（GUI アプリ）の署名・Entitlements 静的検証
```bash
codesign -dvvv --entitlements - /path/to/LocalPlan.app
```
確認項目:
- [ ] `com.apple.security.app-sandbox` が `true` であること。
- [ ] `com.apple.security.network.client` が **存在しない** こと。
- [ ] `com.apple.security.network.server` が **存在しない** こと。
- [ ] `com.apple.security.temporary-exception.*` が **存在しない** こと。

### 5.2 `LocalPlan.app` 実行時のサンドボックス・通信ゼロ検証
- [ ] Activity Monitor の「サンドボックス」列で LocalPlan が **`はい（Yes）`** であること。
- [ ] プロジェクト作成・Issue CRUD・添付追加・検索・マイグレーション・CLI からのリアルタイム反映を一通り操作しながら以下を確認する。

```bash
# プロセスID確認
pgrep -lf LocalPlan

# 該当プロセスのネットワークソケット確認（空であること）
lsof -i -a -p <GUI_PID>

# リアルタイム通信監視（送受信ゼロであること）
nettop -p <GUI_PID>
```
- [ ] Little Snitch / LuLu 導入環境で、LocalPlan 本体および関連 XPC プロセスの外部接続アラートがゼロであること。
- [ ] Sandbox `deny` ログ監査で、意図しない `network-outbound` 等が出ていないこと。

```bash
log stream --predicate 'eventMessage CONTAINS "Sandbox:" AND eventMessage CONTAINS "LocalPlan"'
```

### 5.3 `localplan serve`（ローカル HTTP API）のバインド・認証検証
`localplan serve` を起動した状態で以下を確認する（`<PORT>` は実際の待受ポート、`<TOKEN>` はテスト用トークンに置換）。

```bash
# LISTEN アドレスが 127.0.0.1:<PORT> のみであり、*:<PORT> / 0.0.0.0 および外部宛 ESTABLISHED がないこと
lsof -nP -i -a -p <CLI_PID>

# 1. 無認証リクエストが 401 で拒否されること
curl -i "http://127.0.0.1:<PORT>/v1/projects"

# 2. 不正トークンが 401 で拒否されること
curl -i -H "Authorization: Bearer invalid-token" "http://127.0.0.1:<PORT>/v1/projects"

# 3. 不正 Host ヘッダ（DNS Rebinding 模擬）が 403 で拒否されること
curl -i -H "Host: evil.example" -H "Authorization: Bearer <TOKEN>" "http://127.0.0.1:<PORT>/v1/projects"

# 4. 正当なトークン＋Host で 200 が返り、CORS ヘッダ（Access-Control-Allow-Origin）が含まれないこと
curl -i -H "Authorization: Bearer <TOKEN>" "http://127.0.0.1:<PORT>/v1/projects"
```

確認項目:
- [ ] `lsof` の LISTEN が `127.0.0.1:<PORT>` のみで、外部向け接続がゼロであること。
- [ ] 無認証・不正トークンが `401`、不正 `Host` ヘッダが `403` で拒否されること。
- [ ] レスポンスヘッダに `Access-Control-Allow-Origin` が含まれないこと。
- [ ] `<DATA_DIR>/serve.token` のパーミッションが `0600` であること（`ls -l <DATA_DIR>/serve.token`）。
