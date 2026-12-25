---
description: "Fichiers attachés et texte riche de CyberTrain, sur les tables Active Storage et Action Text de Rails : has_one_attached, has_many_attached, S3, has_rich_text."
source_sha256: 55d5b9e654486df8c5ab8befa39ced108d966adda7003b2c6ed281cc4ee15849
---
# Fichiers attachés et texte riche

Des fichiers et du texte mis en forme gardés à côté des lignes d'un modèle, dans les tables qu'utilisent Active Storage et Action Text de Rails : `has_one_attached` et `has_many_attached`, sur le disque ou dans un bucket compatible S3, et `has_rich_text` avec l'éditeur Trix. Un envoi de fichier écrit comme code de l'application elle-même, cinq colonnes et les méthodes autour, est l'étape [Ajouter une image de couverture](advanced-tutorial.md#attachments) du tutoriel avancé.

## Fichiers attachés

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

`has_one_attached` et `has_many_attached` gardent leurs fichiers dans les
tables de Rails, `active_storage_blobs` et `active_storage_attachments`, et
sur le disque comme les y range le service disque de Rails&nbsp;: sous
`c.storage_root` de config/app.rb (`storage` par défaut&nbsp;; `tmp/test_storage`
dans `cybertrain test`), à `<key[0,2]>/<key[2,2]>/<key>`, avec les clés de
28 caractères et les sommes MD5 de Rails. Une base de données et un
répertoire `storage/` repris d’une application Rails ([Reprendre une base
créée par Rails](models.md#taking-over-a-database-rails-created)) gardent leurs
fichiers.

- `user.avatar` est un `Cybertrain::Storage::Attachment`&nbsp;: `attached?`,
  `attach`, `detach` (le blob reste), `purge`, `filename`,
  `content_type`, `byte_size`, `checksum`, `key`, `download`, `blob`,
  `signed_id`, `url`, `metadata`, `width`, `height`, `analyzed?`,
  `variable?` et `variant` ([Variantes d’images](#image-variants)). `user.photos` répond à `attach`, `to_a`, `each`,
  `count`, `attached?`, `blobs` et `purge`&nbsp;; dans un gabarit, c’est un
  Array d’attachements (`user.photos.size`, `.any?`, `.each`).
- `attach` demande un enregistrement sauvegardé. `user.avatar = file` (ou
  `= nil`) et `user.photos = [files]` attendent la sauvegarde, qui remplace
  ce qui était attaché, comme dans Rails. Les attributs de `new`, `create`,
  `update` et `assign_attributes` font de même&nbsp;:
  `User.create(params.require(:user).permit(:name, :avatar, photos: []))`
  attache les fichiers envoyés par le formulaire (l’id signé d’un envoi
  direct aussi), et `update(avatar: nil)` retire le fichier. Autre chose
  qu’un fichier, un id signé, une liste de ceux-ci ou nil est une
  ArgumentError.
- Un formulaire envoie plusieurs fichiers avec
  `f.file_field :photos, multiple: true` (le nom `user[photos][]` de Rails,
  après un champ caché vide sauf avec `include_hidden: false`).
  `params.nested(:user).attachables(:photos)` les lit dans l’ordre d’envoi,
  comme fichiers envoyés ou, avec `direct_upload: true`, comme id signés des
  blobs&nbsp;; `uploads(:photos)` ne lit que les fichiers envoyés. Affecter la
  liste remplace les fichiers attachés et, comme dans Rails, un formulaire
  envoyé sans fichier choisi les détache tous&nbsp;: pour les garder,
  n’affectez qu’une liste non vide, ou `attach` chaque fichier.
- Un destroy purge les fichiers de l’enregistrement (`dependent: false` les
  garde). La purge est immédiate, pas un job.
- Un blob qu’aucun enregistrement ne tient (un envoi direct dont le
  formulaire n’a jamais été envoyé, un fichier détaché) reste jusqu’à sa
  purge&nbsp;: `Cybertrain::Storage::Blob.unattached` les liste (le
  `unattached` de Rails), et `Cybertrain::Storage.purge_unattached(older_than:
  172_800)` purge ceux créés il y a plus de deux jours et répond combien.
  Planifiez-le dans config/app.rb, comme les applications Rails planifient
  le leur&nbsp;: `Cybertrain::Scheduler.cron("0 3 * * *", "purge unattached
  blobs") { Cybertrain::Storage.purge_unattached }`
  ([Jobs et tâches planifiées](background-and-operations.md)). L’image d’une
  variante est tenue par son enregistrement de variante et n’est pas
  touchée.
- `url_for(attachment)`, `image_tag attachment` et
  `rails_blob_path(attachment)` donnent le chemin de Rails,
  `/rails/active_storage/blobs/redirect/<id signé>/<nom du fichier>`, que
  l’application sert elle-même depuis le fichier&nbsp;: quiconque a l’URL peut
  le lire, comme avec les URL par défaut de Rails&nbsp;; un fichier que seuls
  certains utilisateurs peuvent voir est servi par une action de contrôleur
  qui les vérifie (`send_blob`). Le fichier n’est envoyé inline que si ses
  octets sont une image PNG, JPEG, GIF ou WebP, avec `nosniff` et une
  Content-Security-Policy en bac à sable, comme l’envoie `send_blob`.
- Un fichier que l’application envoie elle-même (ces chemins, celui d’une
  variante, `send_blob` et les URL signées d’une [origine dédiée aux fichiers](#files-on-an-origin-of-their-own)) porte un `ETag` fort et `Accept-Ranges: bytes`. Une
  requête dont le `If-None-Match` contient ce tag reçoit une `304`&nbsp;; un
  GET avec un `Range` d’une seule plage d’octets reçoit une `206` avec ces
  octets, si bien qu’un navigateur peut se déplacer dans une vidéo et qu’un
  téléchargement interrompu peut reprendre, et une `416` quand la plage est
  au-delà de la fin. `If-Range` est respecté avec l’`ETag`. Plusieurs plages
  dans une même requête reçoivent le fichier entier. Le fichier est toujours
  lu en entier en mémoire pour chaque `200` ou `206`.
- Le type de contenu enregistré est celui que montrent les octets quand ils
  en montrent un, sinon celui du client.
- Un blob est analysé comme le font les analyseurs de Rails&nbsp;: `metadata`
  contient `{"identified":true,"width":640,"height":480,"analyzed":true}`
  pour une image PNG, JPEG, GIF ou WebP et `{"identified":true,"analyzed":true}`
  pour tout autre fichier. La taille est lue dans l’en-tête de l’image quand
  le fichier est enregistré, sans libvips&nbsp;; l’orientation EXIF d’un JPEG
  est appliquée, si bien qu’une photo en portrait a la taille sous laquelle
  elle s’affiche. Un envoi direct est analysé quand il est attaché. `width`
  et `height` sont `metadata[:width]` et `metadata[:height]` de Rails (0 si
  ce n’est pas une image)&nbsp;; `metadata` est le texte JSON. Les vidéos, les
  sons et les PDF n’ont ni durée ni nombre de pages.
- `User.with_attached_avatar` (et `with_attached_photos`, aussi sur une
  relation&nbsp;: `User.where(...).with_attached_photos`) charge les
  attachements et les blobs de tous les enregistrements en une requête de
  plus, si bien qu’une page qui liste des utilisateurs avec leur avatar ne
  fait pas une requête par utilisateur. Il précharge là où un `includes` le
  fait (`to_a`, `each`), pas dans `first` ni `find`, et
  `includes(avatar_attachment: :blob)` n’est pas lu&nbsp;: utilisez
  `with_attached_*`. Attacher, affecter ou purger ensuite met à jour la
  liste préchargée&nbsp;; `reload` l’abandonne.
- Non proposés (pour l’instant)&nbsp;: un service par
  attachement (`service:` est refusé&nbsp;; un seul service garde tous les blobs).
  Les id signés sont ceux du framework, pas ceux de Rails (une URL faite par
  Rails ne se résout pas ici). La migration ne met pas de clé étrangère sur
  `blob_id`&nbsp;; celle que Rails a créée reste.
- [`cybertrain generate attachment`](advanced-tutorial.md#attachments)
  reste&nbsp;: il écrit cinq colonnes sur la table du modèle et du code que
  l’application possède. `Cybertrain::BlobStore.purge_orphans` supprime les
  fichiers que ses enregistrements ne désignent plus ([Les fichiers
  qu’aucun enregistrement ne désigne](advanced-tutorial.md#files-no-record-refers-to)).

## Variantes d’images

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

Une variante est une copie redimensionnée d’une image attachée, faite par
[libvips](https://www.libvips.org/) à la première requête de son URL et
gardée comme un blob à part, enregistrée comme Rails le fait&nbsp;: une ligne
de la table `active_storage_variant_records` de Rails et son attachement
`image`. Les requêtes suivantes servent ce blob&nbsp;; purger l’original purge
ses variantes.

- Les options portent les noms d’image_processing de Rails&nbsp;:
  `resize_to_limit: [w, h]` (réduire pour tenir dedans, sans jamais
  agrandir), `resize_to_fit:` (tenir dedans, en agrandissant une image plus
  petite), `resize_to_fill:` (couvrir la taille, puis rogner au centre), une
  seule par variante, et `format:` (`"png"`, `"jpg"`, `"webp"` ou `"gif"`&nbsp;;
  sinon celui de l’original). Les tailles vont jusqu’à 10000.
- libvips n’est nécessaire que là où les variantes sont produites, et
  seulement la bibliothèque&nbsp;: `apt install libvips42t64` (Debian, Ubuntu),
  `brew install vips` (macOS). L’application se compile et tourne sans
  elle&nbsp;; produire une variante lève alors `Cybertrain::Storage::Error`,
  qui le dit. `Cybertrain::Storage.libvips = "/opt/vips/lib/libvips.so.42"`
  dans config/app.rb désigne une copie placée ailleurs. Un binaire pour Linux compilé
  avec `cybertrain build --static` ne peut pas charger libvips et ne produit
  donc aucune variante
  ([Binaires statiques](how-it-works.md#static-binaries)).
- Seul un original PNG, JPEG, GIF ou WebP admet des variantes
  (`variable?`)&nbsp;; pour le reste, `variant` lève une exception et son URL
  répond 404. Un original de plus de `Cybertrain::Storage.variant_max_pixels`
  (40 millions de pixels) est refusé avant d’être décodé. L’orientation EXIF
  est appliquée et les métadonnées supprimées, si bien que la position d’une
  photo n’arrive pas dans la variante.
- L’URL est le chemin representation de Rails&nbsp;; sa clé de variation est
  signée, donc un client ne peut demander que les tailles que vos pages
  demandent. La variante est servie comme son original (une redirection
  vers le bucket avec S3).
- Non proposés&nbsp;: les variantes nommées (`has_one_attached :avatar do |a|
  ...`&nbsp;; une méthode du modèle qui appelle `variant` fait la même chose),
  le `preview` des PDF et des vidéos, les transformations autres que les
  trois redimensionnements et le format.

## Stockage compatible S3

```ruby
# config/app.rb
require "cybertrain/storage/s3"

Cybertrain::Storage.service = Cybertrain::Storage::S3Service.new(
  bucket: ENV.fetch("S3_BUCKET", ""), region: "us-east-1")
# Cloudflare R2: region: "auto", endpoint: "https://<account id>.r2.cloudflarestorage.com"
# MinIO:         endpoint: "http://127.0.0.1:9000" (with c.http_allow_private = true)
```

Les blobs vont alors dans un bucket compatible S3 (AWS S3, R2, MinIO) au
lieu du disque&nbsp;; rien d’autre ne change dans les modèles, les vues ou
les tables. Les clés sont `access_key_id:` et `secret_access_key:`, ou
`AWS_ACCESS_KEY_ID`, `AWS_SECRET_ACCESS_KEY` (et `AWS_SESSION_TOKEN`) quand
elles ne sont pas données. Un objet est nommé par la seule clé du blob,
comme le nomme le service S3 de Rails, et les nouveaux blobs sont écrits
avec le nom de service `"amazon"` (`service_name:` le change)&nbsp;: un
bucket et une base de données écrits par Rails se lisent tels quels.

- Les requêtes sont signées en Signature Version 4 et passent par
  [`Cybertrain::HttpClient`](external-services.md)&nbsp;: chaque attente est
  bornée, et une adresse privée est refusée sauf si `c.http_allow_private`
  est activé. Un envoi transmet Content-MD5, donc le stockage refuse des
  octets modifiés en route.
- `url_for(user.avatar)` donne toujours le chemin de redirection de
  Rails&nbsp;; l’application y répond par un 302 vers un GET présigné valable
  `url_expires_in:` secondes (300), dont le stockage envoie le type et la
  disposition. Le fichier est alors servi depuis l’origine du bucket. Le
  chemin `/proxy/` envoie les octets à travers l’application, comme le mode
  proxy de Rails.
- Un statut que S3 refuse lève `Cybertrain::Storage::Error` (l’opération,
  le statut et le code d’erreur S3)&nbsp;; une panne réseau lève
  `Cybertrain::HttpClient::Error`. Un téléchargement est gardé en mémoire,
  jusqu’à `max_body:` (100 Mio).
- Non proposés&nbsp;: le `config/storage.yml` de Rails (le service s’écrit
  en Ruby dans config/app.rb), les miroirs et les URL publiques (non
  signées).

### Envois directs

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
# le contrôleur : le champ contient l’id signé du blob, ou un fichier sans JavaScript
@user.avatar = params.nested(:user).attachable(:avatar)
@user.save
```

Avec les envois directs activés, le JavaScript `@rails/activestorage` de Rails lui-même envoie le fichier choisi au stockage avant que le formulaire ne parte, et le formulaire ne transporte que l’id signé du nouveau blob. Les points d’accès sont ceux de Rails&nbsp;:

- `POST /rails/active_storage/direct_uploads` prend le nom, le type, la taille et le MD5 du fichier, crée la ligne du blob et répond son JSON avec `signed_id` et l’adresse où envoyer les octets. Il passe après la session et la vérification CSRF&nbsp;: la requête a besoin du jeton de la page, que le JavaScript envoie depuis `csrf_meta_tags`. Une description sans nom de fichier, avec une taille qui n’est pas un entier ou qui dépasse `Cybertrain::Storage.direct_upload_max_bytes` (100&nbsp;Mio), ou avec une somme de contrôle qui n’est pas un MD5 est refusée avec 422.
- Avec le service disque, les octets sont envoyés en PUT à l’application sur `/rails/active_storage/disk/<token>`, un jeton signé pour ce blob qui expire au bout de cinq minutes. Le corps doit avoir la taille, le MD5 et le Content-Type annoncés pour le blob (422 sinon) et tenir dans `c.max_body_bytes` (ou dans la valeur de son chemin dans `c.body_limits`). Le type de contenu enregistré devient celui que montrent les octets, comme pour un envoi par formulaire.
- Avec `S3Service`, le navigateur fait un PUT vers le bucket avec une URL présignée (valable `url_expires_in:`) qui signe la longueur, le MD5 et le type&nbsp;: le bucket n’accepte que ces octets. Le bucket a besoin d’une règle CORS qui autorise le PUT depuis l’origine de l’application avec les en-têtes `Content-Type` et `Content-MD5`.
- `params.attachable(:avatar)` répond le fichier envoyé, ou un fichier qui désigne le blob par l’id signé envoyé par le formulaire&nbsp;; l’enregistrement l’attache sans copier les octets. Un id signé qui ne se vérifie pas lève `Cybertrain::Storage::Error` à l’enregistrement. Renvoyé tel quel (un formulaire d’édition), le blob déjà attaché reste.
- Les points d’accès sont désactivés par défaut, contrairement à Rails où la route existe toujours&nbsp;: une fois activés, quiconque peut ouvrir un formulaire peut créer des blobs. Un blob dont le formulaire n’est jamais envoyé reste non attaché jusqu’à sa suppression ([Fichiers attachés](#attached-files) montre `Cybertrain::Storage.purge_unattached`).

## Une origine dédiée aux fichiers

```ruby
# config/app.rb
Cybertrain.configure do |c|
  c.files_origin = "https://files.example-usercontent.com" if c.production?
end
```

Les fichiers envoyés par les utilisateurs peuvent être servis depuis un second
nom d’hôte de la même application. Un navigateur sépare les origines&nbsp;: un
fichier qu’on parviendrait à faire exécuter comme une page n’y trouverait ni
cookie de session ni page de l’application. Donnez à `c.files_origin`, ou à
`CYBERTRAIN_FILES_ORIGIN`, la valeur `https://host` ou
`https://host:port`&nbsp;; sans cela, rien ne change.

- `url_for(user.avatar)` et les URL des variantes restent les mêmes, sur
  l’origine de l’application. L’application y répond par une 302 vers
  `<origine des fichiers>/rails/active_storage/disk/<jeton>/<nom du fichier>`,
  une URL signée pour ce fichier et valable cinq minutes&nbsp;; expirée ou
  modifiée, elle donne une 404. D’ici là, elle ouvre le fichier à quiconque la
  détient. Les chemins `/proxy/` envoient toujours les octets depuis
  l’application.
- Sur le nom d’hôte des fichiers, l’application répond aux GET et HEAD de ces
  URL et du chemin de santé, et par une 404 à tout le reste&nbsp;: pas de
  pages, pas de fichiers statiques, pas de session. Les URL signées ne
  répondent sur aucun autre nom d’hôte. Le journal des requêtes écrit leur
  jeton `[FILTERED]`.
- Le fichier a les mêmes en-têtes que sans cette origine&nbsp;: son type est
  déterminé par ses octets, seuls un PNG, un JPEG, un GIF ou un WebP sont
  affichés en ligne, avec `nosniff` et une Content-Security-Policy de bac à
  sable.
- `<img>` et les liens fonctionnent tels quels dans les pages de
  l’application. Une application qui a sa propre
  [Content Security Policy](requests.md#content-security-policy-force_ssl-and-hosts)
  ajoute l’origine à `img-src` (`p.img_src :self,
  "https://files.example-usercontent.com"`). Aucun en-tête CORS n’est envoyé,
  donc un script de la page ne peut pas lire le fichier.
- Les fichiers d’un bucket compatible S3 viennent déjà de l’origine du bucket,
  et un envoi direct est toujours un PUT vers l’application&nbsp;: ni l’un ni
  l’autre n’utilise ce réglage.

La pièce jointe à cinq colonnes de
[`cybertrain generate attachment`](advanced-tutorial.md#attachments) envoie son
fichier avec `send_blob`. Pour la servir depuis l’origine des fichiers,
remplacez cet appel par `redirect_to_blob`&nbsp;:

```ruby
# app/controllers/articles_controller.rb
def cover
  redirect_to_blob @article.cover_key, filename: @article.cover_filename, content_type: @article.cover_content_type
end
```

L’action décide toujours qui peut voir le fichier, puis redirige vers une URL
signée. Sans `files_origin`, elle envoie le fichier elle-même, comme
`send_blob`, et une clé sans fichier donne une 404 dans les deux cas&nbsp;:
l’appel fonctionne donc aussi en développement.

Pour le déploiement, faites pointer le second nom d’hôte vers le même serveur,
avec un certificat à lui, et transmettez ses requêtes à l’application sans
modifier l’en-tête `Host`&nbsp;:

```text
# Caddyfile
app.example.com, files.example-usercontent.com {
  reverse_proxy 127.0.0.1:3000
}
```

- Utilisez un domaine enregistré à part de celui de l’application
  (`example-usercontent.com`), pas un de ses sous-domaines&nbsp;: un
  sous-domaine est une autre origine, mais le même site, et une page y peut
  poser des cookies pour le domaine parent.
- L’application lit le nom d’hôte dans `Host` seulement, jamais dans
  `X-Forwarded-Host`&nbsp;; Caddy le conserve, nginx demande
  `proxy_set_header Host $host`. Si le proxy sert lui-même `public/`, ne le
  faites pas pour le nom d’hôte des fichiers.
- `CYBERTRAIN_HOSTS` n’a pas à citer le nom d’hôte des fichiers, et ne doit
  pas le faire&nbsp;: le démarrage refuse une origine sur un des noms d’hôte de
  l’application. Avec `force_ssl`, l’origine doit être en `https`, et les
  requêtes http qu’elle reçoit sont redirigées comme les autres.
- Pour l’essayer en développement, définissez
  `CYBERTRAIN_FILES_ORIGIN=http://127.0.0.1:3000` et ouvrez l’application à
  `http://localhost:3000`. `cybertrain test` le laisse vide sauf si
  `config/app.rb` l’affecte.

## Texte enrichi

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

`has_rich_text` garde le HTML dans la table de Rails elle-même,
`action_text_rich_texts` (une ligne par enregistrement et par nom)&nbsp;:
une base de données écrite par l’Action Text de Rails se lit telle quelle
([Reprendre une base de données créée par
Rails](models.md#taking-over-a-database-rails-created)).

- `article.content` est un `Cybertrain::RichText`, lu au premier usage. Il
  s’affecte avec `content=` ou par `new`, `update` et `assign_attributes`,
  et s’écrit après la ligne de l’enregistrement quand celui-ci est
  sauvegardé (pas quand la validation échoue). Une destruction supprime les
  lignes.
- `<%= article.content %>` affiche le corps nettoyé selon la liste
  d’autorisation d’Action Text (la liste sûre de balises et d’attributs de
  Rails, plus `figure` et `figcaption`) dans la mise en page
  `<div class="trix-content">` de Rails, et rien pour un corps vide. Le
  HTML est stocké tel que le navigateur l’a envoyé et nettoyé à chaque
  affichage.
- `f.rich_text_area` (ou `f.rich_textarea`) écrit la paire d’Action
  Text&nbsp;: un champ caché qui porte le HTML stocké et un `<trix-editor>`
  qui lui est lié. Le framework ne livre aucun JavaScript&nbsp;; Trix vient de
  l’import map ([L’import map](assets.md#the-import-map)), et sa feuille
  de style (`trix/dist/trix.css`) est à ajouter par l’application.
- Non proposés (pour l’instant)&nbsp;: les pièces jointes intégrées (les
  images collées dans l’éditeur demandent des envois directs, d’où
  l’absence de `@rails/actiontext`), `encrypted: true`,
  `store_if_blank: false`, le préchargement `with_rich_text_*` et
  `to_trix_html`. `to_plain_text` change les fins de blocs et `<br>` en
  sauts de ligne et décode les références de caractères courantes&nbsp;; le
  résultat est proche de celui de Rails, sans être le même.
