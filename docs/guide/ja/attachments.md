---
description: "Rails の Active Storage・Action Text のテーブルを使う添付ファイルとリッチテキスト。has_one_attached、S3 互換ストレージ、has_rich_text。"
source_sha256: 6c31ad73607309396d4a3a14bd2604e78b856cae0fd818e79a1b6a2343a15d59
---
# 添付ファイルとリッチテキスト

モデルの行のそばに置くファイルと書式付きテキストです。Rails の Active Storage と Action Text が使うテーブルに保存します：ディスクまたは S3 互換バケットに置く `has_one_attached` と `has_many_attached`、そして Trix エディタで編集する `has_rich_text`。アプリケーション自身のコード（5 つのカラムとそれを扱うメソッド）として書かれるファイルアップロードは、上級チュートリアルの[カバー画像を追加する](advanced-tutorial.md#attachments)にあります。

## 添付ファイル

```sh
cybertrain generate active_storage   # Rails' Active Storage tables, in a migration
cybertrain db migrate
```

```ruby
# app/models/user.rb
class User < ApplicationRecord
  has_one_attached :avatar
  has_many_attached :photos
end
```

```ruby
user.avatar.attach(params.upload(:avatar))                        # an upload
user.avatar.attach(io: File.binread("me.png"), filename: "me.png", content_type: "image/png")
user.avatar = params.upload(:avatar)                              # attached when the record saves
user.photos.attach(io: bytes, filename: "1.jpg")                  # a has_many keeps the others
user.photos = params.nested(:user).attachables(:photos)          # a multiple: true field, at the save
user.avatar.attached?        # true
user.avatar.filename         # "me.png"
user.avatar.download         # the bytes
user.avatar.width            # 640 (and height): read from the image when it was stored
user.avatar.purge            # the attachment, the blob and the file
```

```erb
<% if user.avatar.attached? %><%= image_tag user.avatar, alt: "" %><% end %>
<% user.photos.each do |photo| %>
  <%= link_to photo.filename, rails_blob_path(photo, disposition: "attachment") %>
<% end %>
```

`has_one_attached` と `has_many_attached` は、ファイルを Rails 自身のテーブル `active_storage_blobs` と `active_storage_attachments` に記録し、ディスクには Rails のディスクサービスと同じ配置で置きます：config/app.rb の `c.storage_root`(既定は `storage`、`cybertrain test` では `tmp/test_storage`)の下の `<key[0,2]>/<key[2,2]>/<key>` に、Rails と同じ 28 文字のキーと MD5 チェックサムで保存します。Rails アプリケーションから引き継いだデータベースと `storage/` ディレクトリ([Rails が作ったデータベースを引き継ぐ](models.md#taking-over-a-database-rails-created))は、そのままファイルを読めます。

- `user.avatar` は `Cybertrain::Storage::Attachment` です：`attached?`、`attach`、`detach`(blob は残る)、`purge`、`filename`、`content_type`、`byte_size`、`checksum`、`key`、`download`、`blob`、`signed_id`、`url`、`metadata`、`width`、`height`、`analyzed?`、`variable?`、`variant`([画像バリアント](#image-variants))。`user.photos` は `attach`、`to_a`、`each`、`count`、`attached?`、`blobs`、`purge` に答えます。テンプレートの中では添付の Array です(`user.photos.size`、`.any?`、`.each`)。
- `attach` には保存済みのレコードが要ります。`user.avatar = file`(または `= nil`)と `user.photos = [files]` は保存まで待ち、Rails と同じく、それまでの添付を置き換えます。`new`、`create`、`update`、`assign_attributes` の属性も同じです：`User.create(params.require(:user).permit(:name, :avatar, photos: []))` はフォームが送ったファイル(ダイレクトアップロードの署名付き ID も)を添付し、`update(avatar: nil)` はファイルを外します。ファイル、署名付き ID、それらのリスト、nil 以外は ArgumentError です。
- 複数のファイルは `f.file_field :photos, multiple: true` で送ります(Rails と同じ `user[photos][]` という名前で、`include_hidden: false` でなければ先に空の hidden の input を書きます)。`params.nested(:user).attachables(:photos)` は送られた順に、アップロードされたファイルとして、`direct_upload: true` なら blob の署名付き ID として読みます。`uploads(:photos)` はアップロードされたファイルだけを読みます。リストを代入すると添付は置き換わり、Rails と同じく、ファイルを選ばずに送ったフォームはすべての添付を外します。残したいときは空でないリストだけを代入するか、ファイルごとに `attach` してください。
- destroy はレコードのファイルを消します(`dependent: false` で残す)。消すのはその場で、ジョブではありません。
- どのレコードも持たない blob(フォームが送られなかったダイレクトアップロード、detach したファイル)は、消すまで残ります。`Cybertrain::Storage::Blob.unattached` がそれを一覧し(Rails の `unattached`)、`Cybertrain::Storage.purge_unattached(older_than: 172_800)` は作られてから 2 日を過ぎたものを消して、消した数を返します。Rails のアプリケーションと同じく config/app.rb で定期実行にしてください：`Cybertrain::Scheduler.cron("0 3 * * *", "purge unattached blobs") { Cybertrain::Storage.purge_unattached }`([ジョブと定期タスク](background-and-operations.md))。バリアントの画像はバリアントのレコードが持つので、対象になりません。
- `url_for(attachment)`、`image_tag attachment`、`rails_blob_path(attachment)` は Rails のパス `/rails/active_storage/blobs/redirect/<署名付き ID>/<ファイル名>` を返し、アプリケーション自身がファイルから配信します。Rails の既定の URL と同じく、URL を持つ人は誰でも読めます。一部の利用者にだけ見せるファイルは、それを確かめるコントローラーのアクション(`send_blob`)で配信してください。ファイルが inline で送られるのは、バイト列が PNG、JPEG、GIF、WebP の画像のときだけで、`send_blob` と同じく `nosniff` とサンドボックスの Content-Security-Policy を付けます。
- アプリケーションが送るファイル(これらのパス、バリアントのパス、`send_blob`、[ファイル専用のオリジン](#files-on-an-origin-of-their-own)の署名付き URL)には強い `ETag` と `Accept-Ranges: bytes` が付きます。`If-None-Match` にそのタグがあるリクエストには `304` を返します。1 つのバイト範囲を指定した `Range` 付きの GET には、その部分だけを `206` で返すので、ブラウザは動画をシークでき、中断したダウンロードも再開できます。範囲がファイルの末尾より後ろなら `416` です。`If-Range` は `ETag` で判定します。1 つのリクエストに複数の範囲があれば、ファイル全体を返します。`200` と `206` のたびに、ファイルは全体がメモリに読み込まれます。
- 保存される content type は、バイト列から分かるときはその型、分からないときはクライアントの申告です。
- blob は Rails の解析と同じように解析されます：`metadata` は PNG、JPEG、GIF、WebP の画像なら `{"identified":true,"width":640,"height":480,"analyzed":true}`、それ以外のファイルなら `{"identified":true,"analyzed":true}` です。大きさはファイルを保存するときに画像のヘッダから読み、libvips は使いません。JPEG の EXIF の向きは反映されるので、縦長の写真は表示されるとおりの大きさになります。ダイレクトアップロードは添付したときに解析されます。`width` と `height` は Rails の `metadata[:width]` と `metadata[:height]` にあたり(画像でなければ 0)、`metadata` は JSON の文字列です。動画、音声、PDF の長さやページ数は取りません。
- `User.with_attached_avatar`(`with_attached_photos` も。リレーションにも使えます：`User.where(...).with_attached_photos`)は、全レコードの添付と blob をクエリ一回の追加で読み込みます。ユーザーをアバター付きで並べるページが、ユーザーごとにクエリを出すことはありません。先読みするのは [`includes`](associations.md#preloading-with-includes) と同じ場面です。`includes(avatar_attachment: :blob)` は読まないので、`with_attached_*` を使ってください。先読みの後で添付、代入、削除をすると先読みした一覧も更新され、`reload` で捨てられます。
- (まだ)提供しないもの：添付ごとのサービス(`service:` は拒否。すべての blob を一つのサービスが持ちます)。署名付き ID はこのフレームワーク独自で、Rails のものではありません(Rails が作った URL はここでは解決しません)。マイグレーションは `blob_id` に外部キーを付けません。Rails が作ったものは残ります。
- [`cybertrain generate attachment`](advanced-tutorial.md#attachments) も残ります：モデルのテーブルに 5 つのカラムと、アプリケーションが所有するコードを書きます。どのレコードも参照しなくなったファイルは `Cybertrain::BlobStore.purge_orphans` が削除します（[どのレコードも参照しないファイル](advanced-tutorial.md#files-no-record-refers-to)）。

## 画像バリアント

```erb
<%= image_tag user.avatar.variant(resize_to_limit: [100, 100]) %>
<%= image_tag user.avatar.variant(resize_to_fill: [64, 64], format: "webp"), alt: "" %>
```

```ruby
thumb = user.avatar.variant(resize_to_limit: [300, 0]) # 0 (nil in a template): no bound on that side
thumb.url        # "/rails/active_storage/representations/redirect/<signed id>/limit-300x0--<hmac>/me.png"
thumb.processed  # makes it now (otherwise the first request does)
thumb.download   # the variant's bytes
```

バリアントは添付された画像のサイズを変えた複製です。URL が最初にリクエストされたときに [libvips](https://www.libvips.org/) で作り、独立した blob として保存します。Rails と同じく、Rails の `active_storage_variant_records` テーブルの行と、その `image` 添付として記録します。以降のリクエストはその blob を返し、元の画像を purge するとバリアントも消えます。

- オプションは Rails の image_processing と同じ名前です：`resize_to_limit: [w, h]`(枠に収まるまで縮小し、拡大はしない)、`resize_to_fit:`(枠に収める。小さい画像は拡大する)、`resize_to_fill:`(枠を覆う大きさにして中央で切り抜く)のどれか一つと、`format:`(`"png"`、`"jpg"`、`"webp"`、`"gif"`。省略すると元の形式)。サイズは 10000 までです。
- libvips はバリアントを作る環境でだけ、ライブラリだけが要ります：`apt install libvips42t64`(Debian、Ubuntu)、`brew install vips`(macOS)。なくてもアプリケーションはビルドでき動きます。そのときバリアントを作ろうとすると `Cybertrain::Storage::Error` がその旨を伝えます。別の場所にあるものは config/app.rb で `Cybertrain::Storage.libvips = "/opt/vips/lib/libvips.so.42"` と指定します。`cybertrain build --static` で作った Linux 向けのバイナリは libvips を読み込めないので、バリアントを作れません（[静的バイナリ](how-it-works.md#static-binaries)）。
- バリアントを作れるのは PNG、JPEG、GIF、WebP の元画像だけです(`variable?`)。それ以外では `variant` が例外を上げ、その URL は 404 です。`Cybertrain::Storage.variant_max_pixels`(4000 万)を超える元画像は、デコードする前に拒否します。EXIF の向きを反映し、メタデータは捨てるので、写真の位置情報はバリアントに残りません。
- URL は Rails の representation のパスです。variation key は署名付きなので、クライアントが求められるのはページが使うサイズだけです。バリアントは元の画像と同じように配信します(S3 ならバケットへのリダイレクト)。
- 提供しないもの：名前付きバリアント(`has_one_attached :avatar do |a| ...`。`variant` を呼ぶモデルのメソッドで同じことができます)、PDF や動画の `preview`、3 つのリサイズと形式の変更以外の変換。

## S3 互換ストレージ

```ruby
# config/app.rb
require "cybertrain/storage/s3"

Cybertrain::Storage.service = Cybertrain::Storage::S3Service.new(
  bucket: ENV.fetch("S3_BUCKET", ""), region: "us-east-1")
# Cloudflare R2: region: "auto", endpoint: "https://<account id>.r2.cloudflarestorage.com"
# MinIO:         endpoint: "http://127.0.0.1:9000" (with c.http_allow_private = true)
```

こうすると blob はディスクではなく S3 互換のバケット(AWS S3、R2、MinIO)に保存されます。モデル、ビュー、テーブルはそれ以外何も変わりません。キーは `access_key_id:` と `secret_access_key:` で、省略すると `AWS_ACCESS_KEY_ID`、`AWS_SECRET_ACCESS_KEY`(と `AWS_SESSION_TOKEN`)を使います。オブジェクトは Rails の S3 サービスと同じく blob のキーだけで名付けられ、新しい blob はサービス名 `"amazon"` で書かれます(`service_name:` で変えられます)。Rails が書いたバケットとデータベースはそのまま読めます。

- リクエストは Signature Version 4 で署名され、[`Cybertrain::HttpClient`](external-services.md) を通るので、待ち時間はすべて上限付きで、`c.http_allow_private` を有効にしない限りプライベートアドレスは拒否されます。アップロードは Content-MD5 を送るので、途中で変わったバイト列はストアが拒否します。
- `url_for(user.avatar)` は引き続き Rails のリダイレクト用パスを返します。アプリケーションはそこに、`url_expires_in:` 秒(300)有効な署名付き GET への 302 で答え、型と disposition はストアが送ります。ファイルはそのあとバケットのオリジンから配信されます。`/proxy/` のパスは、Rails のプロキシモードと同じく、バイト列をアプリケーション経由で送ります。
- S3 が拒否したステータスは `Cybertrain::Storage::Error`(操作、ステータス、S3 のエラーコード)を、ネットワークの失敗は `Cybertrain::HttpClient::Error` を発生させます。ダウンロードは `max_body:`(100 MiB)までメモリに保持されます。
- 提供しないもの：Rails の `config/storage.yml`(サービスは config/app.rb に Ruby で書きます)、ミラー、公開(署名なし)URL。

### ダイレクトアップロード

```ruby
# config/app.rb
Cybertrain::Storage.direct_uploads = true
```

```sh
cybertrain importmap pin @rails/activestorage
```

```js
// app/javascript/application.js
import * as ActiveStorage from "@rails/activestorage"
ActiveStorage.start()
```

```erb
<%= form_with model: @user do |f| %>
  <%= f.file_field :avatar, direct_upload: true %>
<% end %>
```

```ruby
# コントローラー：フィールドには blob の署名付き ID が入る(JavaScript が無効ならファイル)
@user.avatar = params.nested(:user).attachable(:avatar)
@user.save
```

ダイレクトアップロードを有効にすると、Rails 自身の `@rails/activestorage` の JavaScript が、フォームの送信前に選ばれたファイルをストレージへ送り、フォームは新しい blob の署名付き ID だけを運びます。エンドポイントは Rails のものです。

- `POST /rails/active_storage/direct_uploads` はファイルの名前、型、サイズ、MD5 を受け取って blob の行を作り、`signed_id` とバイト列の送り先を含む blob の JSON を返します。セッションと CSRF のチェックの後で動くので、リクエストにはページのトークンが要ります(JavaScript が `csrf_meta_tags` から送ります)。ファイル名がない、サイズが整数でないか `Cybertrain::Storage.direct_upload_max_bytes`(100 MiB)を超える、チェックサムが MD5 でない、のいずれかなら 422 で断ります。
- ディスクのサービスでは、バイト列をアプリケーションの `/rails/active_storage/disk/<token>` に PUT します。トークンはその blob 用に署名され、5 分で切れます。本文は、blob を説明したときのサイズ、MD5、Content-Type と一致しなければならず(違えば 422)、`c.max_body_bytes`（パスに `c.body_limits` のエントリがあればその値）に収まる必要があります。保存される content type は、フォームからのアップロードと同じく、バイト列が示す型になります。
- `S3Service` では、ブラウザは長さ、MD5、型を署名した署名付き URL(`url_expires_in:` の間有効)でバケットに PUT するので、バケットはそのバイト列しか受け付けません。バケットには、アプリケーションのオリジンからの PUT を `Content-Type` と `Content-MD5` ヘッダー付きで許す CORS ルールが要ります。
- `params.attachable(:avatar)` は、アップロードされたファイルか、フォームが送った署名付き ID で blob を指すファイルを返します。保存時にバイト列をコピーせずに添付します。検証できない署名付き ID は保存時に `Cybertrain::Storage::Error` を投げます。そのまま送り返された場合(編集フォーム)、添付済みの blob はそのまま残ります。
- Rails ではルートが常にありますが、ここではエンドポイントは既定で無効です。有効にすると、フォームを開ける人は誰でも blob を作れます。フォームが送信されなかった blob は添付されないまま、消されるまで残ります([添付ファイル](#attached-files)が `Cybertrain::Storage.purge_unattached` を示します)。

## ファイル専用のオリジン

```ruby
# config/app.rb
Cybertrain.configure do |c|
  c.files_origin = "https://files.example-usercontent.com" if c.production?
end
```

利用者がアップロードしたファイルを、同じアプリケーションの 2 つ目のホスト名から配信できます。ブラウザはオリジンごとに分けて扱うので、万一ファイルがページとして実行されても、そこにはセッションの Cookie もアプリケーションのページもありません。`c.files_origin` か `CYBERTRAIN_FILES_ORIGIN` に `https://host` または `https://host:port` を設定します。設定しなければ何も変わりません。

- `url_for(user.avatar)` とバリアントの URL は、これまでどおりアプリケーションのオリジンのままです。アプリケーションはそこに、`<ファイルのオリジン>/rails/active_storage/disk/<トークン>/<ファイル名>` への 302 で答えます。この URL はそのファイル用に署名され、5 分間有効です。期限が切れたものや書き換えられたものは 404 です。有効な間は、URL を持つ人は誰でもファイルを開けます。`/proxy/` のパスは、これまでどおりアプリケーションがバイト列を送ります。
- ファイル用のホスト名でアプリケーションが答えるのは、この URL とヘルスチェックのパスへの GET と HEAD だけで、それ以外はすべて 404 です。ページも静的ファイルもセッションもありません。署名付き URL は、ほかのホスト名では答えません。リクエストのログでは、トークンは `[FILTERED]` と書かれます。
- ファイルに付くヘッダーは、オリジンを設定しないときと同じです。型はバイト列から決まり、inline で表示されるのは PNG、JPEG、GIF、WebP だけで、`nosniff` とサンドボックスの Content-Security-Policy が付きます。
- `<img>` とリンクは、アプリケーションのページからそのまま使えます。独自の [Content Security Policy](requests.md#content-security-policy-force_ssl-and-hosts) を持つアプリケーションは、`img-src` にこのオリジンを足してください(`p.img_src :self, "https://files.example-usercontent.com"`)。CORS のヘッダーは送らないので、ページのスクリプトからファイルの中身は読めません。
- S3 互換のバケットのファイルはもともとバケットのオリジンから配信され、ダイレクトアップロードの PUT はこれまでどおりアプリケーションに送られます。どちらもこの設定を使いません。

[`cybertrain generate attachment`](advanced-tutorial.md#attachments) の 5 カラムの添付ファイルは、`send_blob` でファイルを送ります。ファイル用のオリジンから配信するには、その呼び出しを `redirect_to_blob` に変えます。

```ruby
# app/controllers/articles_controller.rb
def cover
  redirect_to_blob @article.cover_key, filename: @article.cover_filename, content_type: @article.cover_content_type
end
```

誰に見せるかは引き続きアクションが決め、そのあと署名付き URL へリダイレクトします。`files_origin` がなければ `send_blob` と同じくアプリケーションがファイルを送り、ファイルのないキーはどちらの場合も 404 なので、開発環境でもそのまま動きます。

デプロイでは、2 つ目のホスト名を専用の証明書付きで同じサーバーに向け、`Host` ヘッダーを変えずにリクエストをアプリケーションへ渡します。

```text
# Caddyfile
app.example.com, files.example-usercontent.com {
  reverse_proxy 127.0.0.1:3000
}
```

- アプリケーションのサブドメインではなく、別に登録したドメイン(`example-usercontent.com`)を使ってください。サブドメインは別のオリジンですが同じサイトで、そこのページは親ドメインの Cookie を設定できます。
- アプリケーションはホスト名を `Host` だけから読み、`X-Forwarded-Host` は読みません。Caddy は `Host` をそのまま渡し、nginx では `proxy_set_header Host $host` が要ります。プロキシが `public/` を直接返している場合、ファイル用のホスト名ではそれを外してください。
- `CYBERTRAIN_HOSTS` にファイル用のホスト名を書く必要はなく、書いてはいけません。アプリケーション自身のホスト名のオリジンは起動時に拒否されます。`force_ssl` が有効ならオリジンは `https` でなければならず、そこへの http のリクエストはほかと同じくリダイレクトされます。
- 開発環境で試すには、`CYBERTRAIN_FILES_ORIGIN=http://127.0.0.1:3000` を設定し、アプリケーションを `http://localhost:3000` で開きます。`cybertrain test` では、`config/app.rb` が代入しない限り未設定です。

## リッチテキスト

```sh
cybertrain generate action_text   # Rails' Action Text table, in a migration
cybertrain db migrate
cybertrain importmap pin trix     # the editor
```

```js
// app/javascript/application.js
import "trix"
```

```ruby
# app/models/article.rb
class Article < ApplicationRecord
  has_rich_text :content
end
```

```erb
<%= form_with model: @article do |f| %>
  <%= f.rich_text_area :content %>
<% end %>

<%= @article.content %>
```

```ruby
params.require(:article).permit(:title, :content)   # as any attribute
article.content = "<div>Hello</div>"                 # written at the save
article.content.body            # the HTML as stored
article.content.to_plain_text   # "Hello"
article.content.blank?          # no text (`<div><br></div>` is blank)
```

`has_rich_text` は HTML を Rails 自身のテーブル `action_text_rich_texts`(レコードと名前ごとに 1 行)に保存します。Rails の Action Text が書いたデータベースはそのまま読めます([Rails が作ったデータベースを引き継ぐ](models.md#taking-over-a-database-rails-created))。

- `article.content` は `Cybertrain::RichText` で、最初に使ったときに読み込まれます。`content=` か、`new`、`update`、`assign_attributes` で代入し、レコードの保存時にレコード自身の行のあとで書かれます(検証に失敗したときは書かれません)。destroy は行を削除します。
- `<%= article.content %>` は、本文を Action Text の許可リスト(Rails の安全なタグと属性のリストに `figure` と `figcaption` を加えたもの)でサニタイズし、Rails の `<div class="trix-content">` レイアウトに入れて出力します。本文が空なら何も出力しません。HTML はブラウザが送ったとおりに保存され、表示のたびにサニタイズされます。
- `f.rich_text_area`(または `f.rich_textarea`)は Action Text の組を書きます。保存された HTML を持つ hidden の input と、それに結び付いた `<trix-editor>` です。フレームワークは JavaScript を同梱しません。Trix はインポートマップから読み込み([インポートマップ](assets.md#the-import-map))、そのスタイルシート(`trix/dist/trix.css`)はアプリケーションが加えます。
- (まだ)提供しないもの：埋め込み添付(エディタに貼った画像はダイレクトアップロードが要るため、`@rails/actiontext` は pin しません)、`encrypted: true`、`store_if_blank: false`、`with_rich_text_*` の先読み、`to_trix_html`。`to_plain_text` はブロックの終わりと `<br>` を改行にし、よく使う文字参照を戻します。Rails のものに近いですが、同じではありません。
