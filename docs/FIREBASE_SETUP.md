# Firebase の設定（共有カレンダー）

Withand の「ふたりで使う」機能は Firebase（Authentication と Cloud Firestore）を使います。
Apple Developer Program は不要です。プッシュ通知は使わず、アプリ内のお知らせとローカル通知で知らせます。
無料の Spark プランで動きます（Cloud Functions は使いません）。

## 1. Firebase プロジェクトを作る
1. https://console.firebase.google.com で「プロジェクトを追加」。Google アナリティクスはオフで構いません。
2. 「iOS アプリを追加」で、Apple バンドル ID に `com.ffuime.withand` を入力。
   - サイドロード時にツールがバンドル ID を書き換えても動きます（ログに警告が出るだけです）。
3. `GoogleService-Info.plist` をダウンロード。**リポジトリにはコミットしないでください**（公開リポジトリのため）。
   SDK の追加・初期化コードの手順は飛ばして構いません（アプリ側で対応済み）。

## 2. Authentication
「Authentication」→「始める」→「Sign-in method」で **匿名** を有効にします。

## 3. Cloud Firestore
1. 「Firestore Database」→「データベースを作成」。ロケーションは `asia-northeast1`（東京）がおすすめ。本番モードで作成。
2. 「ルール」タブに、このリポジトリの `firestore.rules` の内容を貼り付けて「公開」。
3. 「インデックス」は不要です（単一フィールドの並び替えのみ）。

## 4. GitHub Actions に plist を渡す
1. plist を Base64 にします（PowerShell）:
   ```powershell
   [Convert]::ToBase64String([IO.File]::ReadAllBytes("$HOME\Downloads\GoogleService-Info.plist")) | Set-Clipboard
   ```
2. GitHub の `ffuime/cal` →「Settings」→「Secrets and variables」→「Actions」→「New repository secret」。
   名前 `GOOGLE_SERVICE_INFO_PLIST`、値に貼り付け。
3. Actions の「Build IPA」を再実行（または push）。plist が無いビルドでも動きますが、「ふたりで使う」は使えません。

## 5. 使い方
1. ふたりとも IPA をインストールし、カレンダーへのアクセスを許可。
2. 設定 →「ふたりで使う」で名前を入れ、片方が「招待コードを発行」、もう片方が 6 桁のコードを入力して「参加」。
3. 以降、予定作成画面の「相手と共有する」（初期値オン）が付いた予定と、会う日のハートがふたりで共有されます。

## 制限（Apple Developer Program なし）
- プッシュ通知は使えません。相手の変更は、アプリを開いている間はすぐ届き、閉じている間は iOS が許す範囲でバックグラウンド更新して通知します（届かないこともあります）。
- 匿名ログインなので、アプリを削除するとアカウントが失われます。再インストール後はペアを組み直してください（共有データは相手側に残ります）。
- 共有する予定は、今のところ「くりかえし」に対応していません。
