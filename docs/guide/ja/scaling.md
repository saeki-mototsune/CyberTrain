---
description: "CyberTrain アプリケーションを複数のプロセスで動かす。server・worker・feeds の役割、1 つのポートに複数のプロセス、MySQL での複数サーバー。"
source_sha256: dae79f1c43d05b97003759432beddf91cfd773d3189a359ef4aedc97ba76600a
---
# 複数のプロセスとサーバー

最初のデプロイは 1 つのプロセスで足ります。このページは、アプリケーションを複数のプロセスで動かすときに変わることをまとめます：プロセスが受け持てる役割、1 台のサーバーでのプロセスの追加、そして 1 つの MySQL データベースを共有する複数のサーバーです。

## まずは 1 つのプロセスで

`./<app> server` は既定ですべてを行います：HTTP、ストリームのエンドポイント、そして `CYBERTRAIN_WORKER=0` でなければジョブのスレッド、定期タスク、WebSocket のフィードもです。最初のデプロイにはこれ以上は要りません。SQLite でも MySQL でも同じです。CPU コア 1 つでは足りなくなったとき、またはジョブやフィードを Web のプロセスと分けたいときにプロセスを増やします。

## プロセスの役割

同じバイナリが 3 つの役割で動きます。イメージも同じ、データベースも同じです：

| コマンド | 動かすもの |
| --- | --- |
| `./<app> server [PORT]` | HTTP とストリームのエンドポイント。`CYBERTRAIN_WORKER=0` でなければジョブ、定期タスク、フィードも |
| `./<app> worker` | ジョブのスレッドと定期タスク |
| `./<app> feeds [NAME...]` | WebSocket のフィード。すべて、または名前を挙げたもの |

よくある分け方は、プロキシの後ろに `CYBERTRAIN_WORKER=0` の `server` プロセス、1 つ以上の `worker`、そしてアプリケーションが何かを購読するなら `feeds` です。`cybertrain new` は Kamal 用に `config/deploy.yml` へ役割を書きます。`worker` の役割は、`cybertrain generate job` か `generate authentication` がジョブのサブシステムを加えるまでコメントアウトされています。詳しくは[プロセスの役割](background-and-operations.md#process-roles)にあります。

## 1 台のサーバーでプロセスを増やす

<!-- list: points -->
- **1 つのポート。** `CYBERTRAIN_REUSE_PORT=1` にすると各プロセスが `SO_REUSEPORT` で待ち受け、Linux カーネルが接続をプロセスに振り分けます（macOS はバインドはできますが振り分けません）。バイナリが自分でほかのプロセスを起動することはなく、各プロセスは systemd かコンテナの実行環境が起動します。`examples/blog` の記事ページでは、1 プロセスで毎秒約 9,100 リクエスト、2 つで約 16,000、4 つで約 27,600 でした。
- **1 つの SQLite ファイル。** そのサーバーのプロセスはこれを共有します。SQLite の書き込みは 1 つずつなので、読み込みはプロセスの数に応じて伸びますが、書き込みは伸びません。
- **ジョブ、タスク、フィードは 1 回ずつ。** 各ジョブは 1 つのプロセスが取り出し、定期タスクと各フィードは一度に 1 つのプロセス、つまり `cybertrain_leases` のリースを持つプロセスが動かします。ほかのプロセスは待ち、それが止まると引き継ぎます（[複数のワーカー、少なくとも 1 回、停止](background-and-operations.md#several-workers-at-least-once-shutting-down)）。
- **レート制限は共有されます。** `rate_limit` はデータベースで数えるので、すべてのプロセスが一緒に数えます。`store: :memory` で宣言した制限だけがプロセスごとに数えます。
- **`SPINEL_WORKERS` は 1 のまま。** 代わりにプロセスを増やしてください。

systemd のユニットは [docs/deploy.en.md の「Running several processes」](../deploy.en.md#running-several-processes)に、Kamal の役割は [docs/deploy-kamal.md](../deploy-kamal.md) にあります。

## MySQL での複数のサーバー

MySQL 用にビルドしたアプリケーション（`cybertrain new --database=mysql`）は、1 つのデータベースを共有するいくつのホストでも動き、1 つのプロセスのときと同じ保証を保ちます：

<!-- list: points -->
- **ジョブ。** 各ジョブは 1 つのプロセスが取り出し（`FOR UPDATE SKIP LOCKED`）、種類ごとの `concurrency:` の上限はすべてのプロセスを通して守られます。それでもジョブは少なくとも 1 回実行されるので、もう一度実行されても安全なように書いてください。
- **ストリーム。** どのプロセスの購読者も、ストリームのメッセージを 1 回ずつ id の順に受け取ります。トランザクションの中で行ったブロードキャストも同じです（[ブロードキャストがページに届くまで](realtime.md#how-a-broadcast-reaches-a-page)）。
- **定期タスクとフィード。** 定期タスクを動かすのは一度に 1 つのプロセスで、WebSocket の各フィードも 1 つのプロセスが動かします。それが止まると別のプロセスが引き継ぎます。
- **時刻。** フレームワークの時刻（ジョブの `run_at`、ハートビート、リース、キャッシュの期限）はデータベースサーバーの時計から取ります。各プロセスが 1 分に 1 回そのずれを測るので、時計のずれたホストがあっても時刻はずれません。

SQLite ではデータベースは 1 つのホストの上のファイルです。サーバーは 1 台のままにし、その上で上のようにプロセスを増やしてください。

## 計画しておくこと

<!-- list: checklist -->
- 接続数：各プロセスは最大 `pool_size`（4）本の接続を開くので、プロセス数の 4 倍を MySQL サーバーの `max_connections`（既定は 151）より小さく保ってください。
- ファイル：`storage/` に書かれたものは、受け取ったサーバーに残ります。複数のサーバーでは、添付ファイルを [S3 互換のストレージ](attachments.md#s3-compatible-storage)に置いてください。
- 最初のユーザー：`--invite-only` のセットアップトークンは、それを表示したプロセスのメモリにしかありません。サーバーを増やす前に最初のユーザーを作ってください（または `./<app> user EMAIL` を実行してください）。
- 時計：それでも NTP は動かしておいてください。自分の時計がデータベースサーバーの時計から 5 秒より大きくずれているプロセスは警告をログに書きます。
- ブロードキャストするトランザクション：短く保ってください。トランザクションが 10 秒より長く開いたままのブロードキャストは、もう他のプロセスのストリームを止めず、遅れて、id の順序から外れて、警告付きで配られます。
- プライマリは 1 つ：マルチプライマリのクラスタには対応していません。読み取りレプリカは
  モデルの読み取りに使えます（[読み取りレプリカ](models.md#read-replicas)）。

MySQL そのものの設定（`DATABASE_URL` や TLS など）は[設定の「MySQL」](configuration.md#mysql)にあります。

## コピーを増やす

<!-- list: points -->
- **Kamal。** `config/deploy.yml` の役割の下にホストを追加します。どの役割も同じイメージで動きます（[docs/deploy-kamal.md](../deploy-kamal.md)）。
- **AWS Fargate と Cloud Run。** 上の点を計画したうえで、サービスの desired count や最大インスタンス数を増やします（[docs/deploy-cloud.md](../deploy-cloud.md)）。
- **systemd。** [docs/deploy.en.md](../deploy.en.md) の Part 9 が、1 台のサーバーでのプロセスの追加と役割の分け方を説明します。
- **Rails と並べて。** cybertrain-rails では、各 Rails ホストがそれぞれの CyberTrain サーバーを横で動かします。MySQL なら、それらはジョブ、ストリーム、定期タスク、フィードを 1 つのアプリケーションとして共有します（[両方をデプロイする](migrating-from-rails.md#deploy-both)）。
