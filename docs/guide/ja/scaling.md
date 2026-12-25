---
description: "CyberTrain アプリケーションを複数のプロセスで動かす。server・worker・feeds の役割、1 つのポートに複数のプロセス、MySQL での複数サーバー。"
source_sha256: f1bd47c7fdcb841bc53d959529fd48448abe28546d701c00b84dd0421932605f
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

## 顧客ごとに 1 つのプロセス

多くの顧客に提供するアプリケーションでは、顧客どうしを分けておけます：バイナリは 1 つ、プロセスは顧客ごとに 1 つで、データベース、秘密鍵、ポート、システムユーザーをそれぞれに持たせます。こうしたプロセスは、ほとんどの時間は何もしていません。そこで systemd がポートを受け持ち、リクエストが来たときにプロセスを起動します。しばらく誰も使わなければ、プロセスは自分で終了します（`CYBERTRAIN_IDLE_EXIT`）。

ほぼ空のデータベースの `examples/blog` では、止まっているプロセスへの最初のリクエストに約 40 ms で応答しました。100 個を同時に動かしたときのメモリは 1 つあたり約 8 MB で、終了したあとは 0 です。

次のファイルは、`cybertrain build --static` でビルドして `/opt/blog/blog` に置いた `blog` 用です：

```ini
# /etc/systemd/system/blog@.socket
[Unit]
Description=the port of blog for %i

[Install]
WantedBy=sockets.target
```

```ini
# /etc/systemd/system/blog@.service
[Unit]
Description=blog for %i
Requires=blog@%i.socket
After=network.target
StartLimitIntervalSec=0

[Service]
User=blog-%i
StateDirectory=blog/%i
StateDirectoryMode=0700
WorkingDirectory=/var/lib/blog/%i
EnvironmentFile=/etc/blog/%i.env
Environment=CYBERTRAIN_IDLE_EXIT=300
Environment=CYBERTRAIN_TRUSTED_PROXY=1
ExecStartPre=/opt/blog/blog migrate
ExecStart=/opt/blog/blog
Restart=on-failure
RestartSec=2
TimeoutStartSec=infinity
TimeoutStopSec=15
NoNewPrivileges=true
ProtectSystem=strict
PrivateTmp=true
```

新しい顧客に必要なのは、システムユーザー、秘密鍵、ポートです：

```sh
customer=acme
port=4001
sudo useradd --system --shell /usr/sbin/nologin "blog-$customer"
sudo install -d -m 700 /etc/blog
echo "CYBERTRAIN_SECRET_KEY_BASE=$(openssl rand -hex 64)" | sudo install -m 600 /dev/stdin "/etc/blog/$customer.env"
sudo mkdir -p "/etc/systemd/system/blog@$customer.socket.d"
printf '[Socket]\nListenStream=127.0.0.1:%s\n' "$port" | sudo tee "/etc/systemd/system/blog@$customer.socket.d/port.conf" > /dev/null
sudo systemctl daemon-reload
sudo systemctl enable --now "blog@$customer.socket"
```

プロキシは、顧客ごとのホスト名をそのポートに送ります。Caddy なら `acme.example.com { reverse_proxy 127.0.0.1:4001 }` です。ユニットは、プロキシが伝えるアドレスとスキームを信頼します（`CYBERTRAIN_TRUSTED_PROXY`）。メールのリンクに使うアドレスなど、顧客ごとのほかの設定は `/etc/blog/acme.env` に書きます。最初の起動で `/var/lib/blog/acme` ができます。1 つの顧客に対するコマンドは、その顧客のユーザーとして、そこで実行します：

```sh
sudo systemctl start blog@acme
sudo systemd-run --pty --uid=blog-acme -p WorkingDirectory=/var/lib/blog/acme \
  -p EnvironmentFile=/etc/blog/acme.env /opt/blog/blog user ann@example.com
```

<!-- list: points -->
- **「使われている」の基準。** 接続が開いていれば使われているとみなすので、ストリームを受け取っているページがあればプロセスは終了しません。プロキシはリクエストのあとも接続を開いたままにし、サーバーはそれを 15 秒後に閉じます。時間はそこから数えます。毎分問い合わせるヘルスチェックや監視があると、すべてのプロセスが動き続けます。
- **ジョブ。** 待っているジョブか実行中のジョブがある間、プロセスは終了しません。来週が期限のジョブでも同じです。その時刻に起動するものがないからです。失敗して次の試行を待つジョブも数えます。
- **定期タスク**は、プロセスが止まっている間は動きません。期限を過ぎた `every` のタスクは次の起動時に実行され、`cron` のタスクは `catch_up: true` を付けたものだけが実行されます。訪問者がいなくても実行する必要があるときは、下のタイマーを加えます（`sudo systemctl enable --now blog@acme.timer`）。
- **WebSocket のフィード**は終わることがないので、それを動かすプロセスも終了しません。
- **更新。** バイナリを置き換えて、下のように、動いているプロセスを再起動します。その間に来たリクエストは待ち、プロセスを動かし続けていたジョブは新しいプロセスで続きます。止まっている顧客のデータベースは、次にそのプロセスが起動するときにマイグレーションされます。先にデータベースをバックアップしてください。
- **サーバーの再起動のあと**は、ポートだけが開いています。待っていたジョブとフィードは、リクエストかタイマーを待ちます。タイマーはサーバーの起動後にも動きます。
- **起動の失敗**は、訪問者があきらめたあとも、成功するまで 2 秒ごとにやり直します。理由は `journalctl -u blog@acme` にあります。やめさせるには `sudo systemctl stop blog@acme.socket blog@acme.service` を実行します。

```ini
# /etc/systemd/system/blog@.timer
[Unit]
Description=start blog for %i once a day and after a boot

[Timer]
OnBootSec=1min
OnCalendar=*-*-* 04:05:00 UTC
RandomizedDelaySec=10min
Persistent=true

[Install]
WantedBy=timers.target
```

```sh
sudo install -m 755 blog /opt/blog/blog
sudo systemctl try-restart 'blog@*.service'
```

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
