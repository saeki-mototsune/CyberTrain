---
source_sha256: 6e56a5c6b6040ae962634acfcbe11c8a59eb662a3f46f4fce98830c6231458db
title: ガイド
description: "CyberTrain のガイド一覧。ブログを一歩ずつ作るチュートリアル、応用チュートリアル、モデルからテストまでフレームワークの分野ごとのガイド。"
---
# ガイド

API リファレンス以外に CyberTrain のドキュメントが扱うすべて：ブログを一歩ずつ作るチュートリアル、それをさらに進める発展編のチュートリアル、そしてフレームワークの各分野のガイドです。

<!-- list: next-list -->
- [**チュートリアル**](tutorial.md) — ブログを一歩ずつ作る：インストール、記事のスキャフォールド、バリデーション、記事の下にネストしたコメント、テスト
- [**発展編チュートリアル**](advanced-tutorial.md) — ブログをさらに進める：コンポーネントとヘルパー、Turbo によるライブコメント、バックグラウンドジョブ、JSON、サインイン、画像のアップロード、デプロイ用のビルド
- [**インストール**](install.md) — 必要なもの、`cybertrain` コマンド、Spinel とフレームワークのインストールの仕組み
- [**仕組み**](how-it-works.md) — ビルド時のコード生成、アプリが require する任意のサブシステム、インタプリタで動くビュー、サーバー、FFI 経由の SQLite、開発ループ、Rails との違いの表
- [**モデルとデータベース**](models.md) — マイグレーション、カラムの型、クエリ、バリデーション、変更の追跡、暗号化されたカラム、トランザクション、Rails のデータベースの引き継ぎ、MySQL
- [**関連付けと継承**](associations.md) — 外部キーや宣言による `belongs_to`・`has_many`・`has_one`、スコープ、親と子をまとめた保存、through・`has_and_belongs_to_many`・ポリモーフィックな関連付け、delegated type、`includes`、ネストした属性、単一テーブル継承
- [**添付ファイルとリッチテキスト**](attachments.md) — Rails の Active Storage のテーブルを使う `has_one_attached` と `has_many_attached`、ディスクまたは S3 互換ストレージ、Trix で編集する `has_rich_text`
- [**リクエスト**](requests.md) — ルーティング、フォーマットと `respond_to`、コンサーン、Strong Parameters、HTTP キャッシュ、Cookie と暗号化されたセッション、`Current`、HTTP Basic 認証、レート制限、Content Security Policy、`force_ssl` とホストの確認、ヘッダー、クエリ文字列とリクエストボディ
- [**認証**](authentication.md) — `generate authentication`：サインイン、サインアップか招待制、パスワードリセット、確認、ロックアウト、ログインしたままにする、アカウントページ、管理者ユーザー
- [**AI エージェントとほかのプログラム**](agents.md) — ルートの `agent: true`、`generate agent_tokens`、プログラムごとのトークン、送れるものと受け取るもの、MCP での Claude Code などのエージェントの接続、呼び出しの記録、OpenAPI 文書
- [**アセット**](assets.md) — ダイジェスト付きのスタイルシート、画像、JavaScript、CSS の `url()`、ヘルパー、インポートマップ、配信と保持
- [**国際化**](i18n.md) — `config/locales` の辞書、`t` と `l`、遅延ルックアップ、複数形、リクエストごとのロケールの選び方、翻訳されるバリデーションメッセージ、同梱の英語と日本語
- [**設定**](configuration.md) — `config/app.rb`、環境変数、タイムゾーン
- [**バックグラウンド処理と運用**](background-and-operations.md) — ジョブクラス、再試行、`every` と `cron` のタスク、ジョブページ、`worker` と `feeds` のプロセスの役割、キャッシュストア、コンソール、`lib/tasks` の Rake タスク、バックアップ、ヘルスチェック
- [**複数のプロセスとサーバー**](scaling.md) — `server`・`worker`・`feeds` の役割、1 つのポートに複数のプロセス、1 つの MySQL データベースを共有する複数のサーバー、そして計画しておくこと
- [**ログとエラー報告**](logs-and-errors.md) — ログの行、レベルと JSON 行、リクエスト ID とタグ、`Cybertrain.error`、サブスクライバーとフィルター、エラーコレクターへの送信、`Notifications`
- [**リアルタイム**](realtime.md) — Server-Sent Events または WebSocket の上の Turbo Streams、アクション・ジョブ・フィードからのブロードキャスト、署名付きストリーム名、フィードのヘルス
- [**外向きの HTTP、WebSocket フィード、メール**](external-services.md) — ストリーミング・gzip・Server-Sent Events の `HttpClient`、タイマーと再起動の `WebSocket.subscribe`、HTML メールと `deliver_later` の `Mailer`、受信メールのメールボックス
- [**テスト**](testing.md) — アプリのテストの書き方、外向きの呼び出し、ジョブ、ログとエラー報告、CI
- [**アプリケーションを検査する**](check.md) — `cybertrain check`：存在しないパーシャル、ヘルパー、ルート、アクション、カラム、メソッド、翻訳を 1 秒ほどで見つけ、人向けの表示と、プログラムや AI エージェント向けの JSON で出す
- [**Rails からの移行**](migrating-from-rails.md) — Rails アプリケーションを移す：cybertrain-rails gem で 1 ルートずつ、または一度に全部。移植のときに各ファイルに必要な書き換え
- [**アップグレード**](upgrading.md) — アプリケーションを新しいリリースに移す：コマンド付きのステップごとの手順と、各リリースの注意点
- [**spin パッケージと gem のジェネレータ**](generator-gems.md) — spin パッケージやインストールした gem が `cybertrain generate` に加えるジェネレータの使い方と書き方
- [**テンプレート言語**](template-language.md) — ヘルパー、コンポーネント、フォームビルダー、`app/views/**/*.html.erb` のテンプレートが呼び出せるもの
