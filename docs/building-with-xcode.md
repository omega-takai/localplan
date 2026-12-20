# Xcode でのビルド・署名手順

`LocalPlan.app` をローカルの Xcode でビルド・起動・配置する手順。

## 要件

- macOS 26.0+（Apple Silicon）
- Xcode（Swift 6.2+ 対応）
- Apple Account（無料の通常アカウントで可）

## 1. Apple Account へのサインイン（初回のみ）

リポジトリルートでプロジェクトを開きます。

```bash
open LocalPlan.xcodeproj
```

初回は依存パッケージ（`GRDB.swift`）の取得に数十秒かかります。画面上部中央の進捗表示が落ち着くまで待ちます。

1. メニューバー **Xcode → Settings…**（`⌘,`）→ **Accounts** を開きます。
2. 左下の **`+`** → **Apple ID** を選択してサインインします。

## 2. 署名設定（初回のみ）

個人の署名情報を Git に含めないよう、`Local.xcconfig`（`.gitignore` 対象）で上書きします。

1. テンプレートをコピーします。

```bash
cp Local.xcconfig.template Local.xcconfig
```

2. Team ID（10 桁の英数字）を確認します。

```bash
security find-identity -v -p codesigning
```

- 証明書が表示されない場合は、Xcode 左ペインの **`LocalPlan`** プロジェクト → `TARGETS` の **`LocalPlan`** → **Signing & Capabilities** を開き、`Team` から自身のアカウントを選択すると自動で作成されます。確認後、`project.pbxproj` の差分が不要であれば戻します。

```bash
git checkout LocalPlan.xcodeproj/project.pbxproj
```

3. `Local.xcconfig` に Team ID と任意の Bundle ID を記入します。

```xcconfig
DEVELOPMENT_TEAM = <TEAM_ID>
PRODUCT_BUNDLE_IDENTIFIER = com.<your-handle>.localplan
```

## 3. ビルドと実行

1. 画面上部中央の実行先が **`LocalPlan > My Mac`** になっていることを確認します。
2. 左上の再生ボタン **`▶`** または **`⌘R`** を押します。
3. ビルド完了後、`LocalPlan.app` が起動します。

| ショートカット | 動作 |
|---|---|
| `⌘R` | ビルドして実行 |
| `⌘B` | ビルドのみ |
| `⌘.` | 実行停止 |
| `⇧⌘K` | ビルドキャッシュをクリーン |

## 4. `/Applications` への配置

Xcode を開かずに起動したい場合は、アプリ本体を書き出します。

1. メニューバー **Product → Archive** を実行します。
2. 開いた **Organizer** ウィンドウで **Distribute App → Custom → Copy App** を選択し、任意のフォルダへ書き出します。
3. 書き出された `LocalPlan.app` を `/Applications` へ移動します。

## 5. コマンドラインでの簡易ビルド（ad-hoc 署名）

Xcode GUI や Team ID を使わずにローカルビルドして起動する手順。

```bash
xcodebuild \
  -project LocalPlan.xcodeproj \
  -scheme LocalPlan \
  -configuration Release \
  -derivedDataPath /tmp/localplan-build \
  CODE_SIGN_IDENTITY="-" \
  CODE_SIGNING_REQUIRED=NO \
  AD_HOC_CODE_SIGNING_ALLOWED=YES \
  build

open /tmp/localplan-build/Build/Products/Release/LocalPlan.app
```

> ad-hoc 署名は再ビルドごとに macOS TCC 権限の再確認が発生するため、日常利用には `Apple Development` 署名ビルドを推奨します。

## 6. よくあるトラブル

- **「Failed to register bundle identifier」と表示される**  
  `Local.xcconfig` の `PRODUCT_BUNDLE_IDENTIFIER` を別の一意な逆ドメイン名へ変更します。
- **パッケージ解決が終わらない**  
  ネットワーク接続を確認し、**File → Packages → Resolve Package Versions** を再実行します。
- **無料 Apple Account で起動できなくなる**  
  無料アカウントのプロビジョニングは一定期間（約 7 日）で期限切れになります。Xcode で再度 `⌘R` または Archive を実行して再署名します。
