---
source_sha256: 5fb0d099028c0d27faaba256dd92ce7d9f2fa53c1710e97e732fb6630f0e8c59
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
- [**モデルとデータベース**](models.md) — マイグレーション、カラムの型、クエリ、関連付け、バリデーション、暗号化されたカラム、トランザクション、Rails のデータベースの引き継ぎ
- [**リクエスト**](requests.md) — ルーティング、フォーマットと `respond_to`、コンサーン、Strong Parameters、HTTP キャッシュ、Cookie と暗号化されたセッション、レート制限、Content Security Policy、`force_ssl` とホストの確認、ヘッダー、クエリ文字列とリクエストボディ
- [**認証**](authentication.md) — `generate authentication`：サインイン、サインアップか招待制、パスワードリセット、確認、ロックアウト、ログインしたままにする、アカウントページ、管理者ユーザー
- [**アセット**](assets.md) — ダイジェスト付きのスタイルシート、画像、JavaScript、CSS の `url()`、ヘルパー、インポートマップ、配信と保持
- [**国際化**](i18n.md) — `config/locales` の辞書、`t` と `l`、遅延ルックアップ、複数形、リクエストごとのロケールの選び方、翻訳されるバリデーションメッセージ、同梱の英語と日本語
- [**設定**](configuration.md) — `config/app.rb`、環境変数、タイムゾーン
- [**バックグラウンド処理と運用**](background-and-operations.md) — ジョブクラス、再試行、`every` と `cron` のタスク、ジョブページ、`worker` と `feeds` のプロセスの役割、キャッシュストア、コンソール、`lib/tasks` の Rake タスク、バックアップ、ヘルスチェック
- [**ログとエラー報告**](logs-and-errors.md) — ログの行、レベルと JSON 行、リクエスト ID とタグ、`Cybertrain.error`、サブスクライバーとフィルター、エラーコレクターへの送信
- [**リアルタイム**](realtime.md) — Server-Sent Events または WebSocket の上の Turbo Streams、アクション・ジョブ・フィードからのブロードキャスト、署名付きストリーム名、フィードのヘルス
- [**外向きの HTTP、WebSocket フィード、メール**](external-services.md) — ストリーミング・gzip・Server-Sent Events の `HttpClient`、タイマーと再起動の `WebSocket.subscribe`、HTML メールと `deliver_later` の `Mailer`
- [**テスト**](testing.md) — アプリのテストの書き方、外向きの呼び出し、ジョブ、ログとエラー報告、CI
- [**Rails からの移行**](migrating-from-rails.md) — Rails アプリケーションを移す：cybertrain-rails gem で 1 ルートずつ、または一度に全部。移植のときに各ファイルに必要な書き換え
- [**アップグレード**](upgrading.md) — アプリケーションを新しいリリースに移す：コマンド付きのステップごとの手順と、各リリースの注意点
- [**テンプレート言語**](template-language.md) — ヘルパー、コンポーネント、フォームビルダー、`app/views/**/*.html.erb` のテンプレートが呼び出せるもの
