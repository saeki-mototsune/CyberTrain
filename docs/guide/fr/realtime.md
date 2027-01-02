---
description: "Mettre à jour les pages ouvertes sans rechargement : Turbo Streams sur Server-Sent Events ou WebSocket, diffusés depuis une action, un job ou un flux."
source_sha256: ba9905297ccc292910a83f9d0790fbf913000960936ef877b01c253f522d911e
---
# Temps réel : des flux vers le navigateur

Poussez des changements vers les pages ouvertes sans rechargement&nbsp;: des
Turbo Streams sur Server-Sent Events ou WebSocket, une diffusion depuis une
action, un job ou un flux, et les mêmes flux pour votre propre JavaScript.

## Ajouter le paquet

Les diffusions, le point d’accès des flux et les helpers de flux sont dans le
paquet spin [cybertrain-hotwire](https://github.com/saeki-mototsune/cybertrain-hotwire).
Ajoutez-le à l’application et lancez son générateur&nbsp;:

```shell terminal — le répertoire de l’application
cybertrain spin add cybertrain-hotwire --git https://github.com/saeki-mototsune/cybertrain-hotwire --ref v0.2.1
cybertrain generate hotwire
```

Le générateur ajoute `require "cybertrain/streams"` à `bin/<app>.rb` et à
`bin/db.rb`, épingle Turbo et l’importe ([Turbo Streams](#turbo-streams)), et
laisse tel quel ce qui est déjà là. `require "cybertrain"` et
`require "cybertrain/mysql"` ne chargent pas les flux&nbsp;: la ligne est donc
nécessaire à côté d’eux aussi. Sans elle, `spin run gen` s’arrête au premier
`turbo_stream_from` et nomme la ligne et le paquet
([Sous-systèmes](how-it-works.md#subsystems)).

Une application n’a pas besoin du paquet pour `turbo_frame_tag`, `dom_id`,
`format.turbo_stream`, `render turbo_stream:` ou la
[diffusion en continu depuis une action](#streaming-from-an-action).

## Comment une diffusion atteint une page

Une page s’abonne à un ou plusieurs flux nommés&nbsp;; n’importe quelle partie
de l’application diffuse vers un flux par son nom&nbsp;; chaque page abonnée
reçoit le message en un dixième de seconde environ.

- **Les flux ont des noms.** Un nom est un texte court quelconque
  (`"alerts"`), ou un enregistrement, dont le nom est sa table et son id
  (`"articles:12"`, `Cybertrain::Stream.name_for(@article)`).
- **Une diffusion est une ligne.** `Cybertrain::Stream.broadcast(name, payload)`
  insère une ligne dans `cybertrain_messages`, une table que le framework crée
  lui-même dans la base de données de l’application. Dans une
  `DB.transaction`, le message ne part que si la transaction est validée.
  Parce que c’est une ligne, une diffusion fonctionne depuis tout processus
  qui partage la base&nbsp;: une requête, un job dans un processus `worker`,
  un callback de flux, une tâche de `lib/tasks`. Sur MySQL, l’id d’un message est
  pris à l’INSERT et visible au COMMIT. Le poller du processus qui a
  diffusé attend sa propre transaction ouverte avant de livrer quoi que ce
  soit de plus récent&nbsp;: dans un processus, les messages arrivent donc
  dans l’ordre des id, comme sur SQLite&nbsp;; gardez courte une transaction
  qui diffuse, car les messages suivants (de tous les flux) l’attendent. Le
  poller d’un autre processus attend un id qu’il n’a pas encore vu, jusqu’à
  1 s pour un id qui s’avère annulé et jusqu’à 10 s pour un id dont la
  transaction est encore ouverte&nbsp;; au-delà, il passe et livre le message
  en retard, hors de l’ordre des id, avec un avertissement
  ([Configuration, «&nbsp;MySQL&nbsp;»](configuration.md#mysql)).
- **Chaque processus web interroge la table.** Un thread par processus
  `server` (le poller des flux) lit les nouvelles lignes toutes les
  `stream_poll_ms` (100&nbsp;ms) et remet chacune aux navigateurs que ce
  processus tient. Il supprime une fois par minute les lignes plus vieilles
  que `stream_retention` (60&nbsp;secondes).
- **Le navigateur se connecte à un seul point d’entrée**,
  `/cybertrain/stream`, en Server-Sent Events (`EventSource`) ou en
  WebSocket, avec un jeton signé qui nomme les flux qu’il a le droit de lire
  ([Noms de flux signés](#signed-stream-names)).

Il n’y a rien à démarrer&nbsp;: `./<app> server` fait tourner le poller et
sert le point d’entrée. `config.stream_path = ""` désactive toute la
fonctionnalité.

## Turbo Streams

[Turbo](https://turbo.hotwired.dev) met une page à jour à partir d’éléments
`<turbo-stream action="append" target="comments">`, comme le font les
applications Rails 8. `cybertrain generate hotwire` charge Turbo par l’import
map ([L’import map](assets.md#the-import-map))&nbsp;: il épingle la dernière
version, comme le fait `cybertrain importmap pin @hotwired/turbo`, et décommente
l’import que `cybertrain new` a écrit. Abonnez ensuite une page avec
`turbo_stream_from`&nbsp;:

```ruby config/importmap.rb
pin "application"
pin "@hotwired/turbo", to: "https://cdn.jsdelivr.net/npm/@hotwired/turbo@8.0.12/+esm"
```

```javascript app/javascript/application.js
import "@hotwired/turbo"
```

```erb app/views/articles/show.html.erb (extrait)
<%= turbo_stream_from @article %>
<div id="comments">
  <% @article.comments.each do |comment| %>
    <%= render "comments/comment", comment: comment %>
  <% end %>
</div>
```

`turbo_stream_from` écrit un seul élément `<turbo-stream-source>`. Ses
arguments sont les parties du nom d’un seul flux, comme dans Rails (des
Strings, des Symbols et des enregistrements)&nbsp;:
`turbo_stream_from @article, :comments` est le flux `"articles:12:comments"`,
auquel `broadcast_append_to(@article, :comments, target: "comments", ...)`
envoie. `turbo_stream_from streams: [@article, [@user, :alerts]]` abonne la
page à plusieurs flux, 16 au plus, avec un seul élément et un seul jeton. Toute
autre option (`id:`, `class:`, `data:`) est un attribut de l’élément.

Turbo l’ouvre comme un `EventSource`&nbsp;;
`turbo_stream_from @article, ws: true` donne à la place une URL `ws://`
(`wss://` derrière HTTPS), que Turbo ouvre comme un WebSocket. Dans les deux
cas, la page n’a besoin d’aucun JavaScript de votre part. Turbo ne rouvre
pas un WebSocket perdu (coupure réseau, redémarrage du serveur)&nbsp;: cette
page ne reçoit plus rien jusqu’à son rechargement, là où un `EventSource` se
reconnecte tout seul et rejoue ce qu’il a manqué. Gardez la valeur par défaut
sauf besoin de WebSocket, ou reconnectez depuis votre propre JavaScript
(`&after=`, ci-dessous).

Diffusez ensuite depuis l’action qui a changé quelque chose&nbsp;:

```ruby app/controllers/comments_controller.rb (extrait)
def create
  @comment = @article.comments.build(comment_params)
  if @comment.save
    Cybertrain::Stream.broadcast_append_to(@article, target: "comments",
                                           partial: "comments/comment", locals: { comment: @comment })
  end
  redirect_to article_path(@article), status: :see_other
end
```

`broadcast_append_to(stream, target:, ...)` rend le contenu, l’enveloppe dans
un élément `<turbo-stream>` et le diffuse. Le contenu est l’un de
`partial:` avec `locals:` (rendu par `Cybertrain::Views.render_partial`),
`component:` (un [composant de vue](template-language.md#components)) ou
`html:` (échappé sauf s’il s’agit d’une `SafeString`). La cible est un id
DOM, ou un enregistrement, dont l’id DOM est `dom_id(record)`
(`"comment_7"`). Les autres fonctionnent de la même façon&nbsp;:
`broadcast_replace_to`, `broadcast_update_to`, `broadcast_prepend_to`,
`broadcast_before_to`, `broadcast_after_to`,
`broadcast_remove_to(stream, target:)` et `broadcast_refresh_to(stream)`
(Turbo&nbsp;8 recharge la page avec le morphing).

Turbo transforme aussi les liens et les formulaires en requêtes fetch (Turbo
Drive). Le scaffold répond déjà comme Turbo l’attend&nbsp;: une redirection
après un formulaire réussi, en 303 après un PATCH ou un DELETE, et 422 avec le formulaire à nouveau après un
échec.

### Répondre à un formulaire par un Turbo Stream

Un formulaire que Turbo soumet accepte `text/vnd.turbo-stream.html`, donc le
format de la requête est `:turbo_stream`. Pour répondre par un flux plutôt
que par une redirection, listez ce format, comme dans Rails
([Formats et `respond_to`](requests.md#formats-and-respond_to))&nbsp;:

```ruby
def destroy
  @comment = Comment.where(article_id: @article.id).find(params[:id])
  @comment.destroy
  respond_to do |format|
    format.turbo_stream { render turbo_stream: turbo_stream.remove(@comment) }
    format.html { redirect_to article_path(@article), status: :see_other }
  end
end
```

`turbo_stream` construit `replace`, `update`, `append`, `prepend`, `before`,
`after` et `remove`, chacun aussi sous la forme `replace_all`, etc., avec un
sélecteur CSS pour cible, ainsi que `refresh`. La cible est un id DOM, un
enregistrement ou `[record, :prefix]`. Le contenu est l’un de&nbsp;: un second
argument (un enregistrement est rendu avec son propre partial&nbsp;; un texte
est échappé sauf s’il s’agit d’une `SafeString`), `partial:` avec `locals:` ou
`collection:`, `template:`, `html:` et, dans un template, un bloc&nbsp;; sans
aucun d’eux, un enregistrement donné pour cible est rendu avec son partial.
`method: :morph` demande à Turbo le morphing de l’élément. Un
`format.turbo_stream` sans bloc rend
`<action>.turbo_stream.erb`, sans le layout, et le même constructeur y est un
helper (`<%= turbo_stream.append "comments", html: render(component: "comment", comment: @comment) %>`, tiré du `create.turbo_stream.erb` d’examples/blog). Hors d’un
contrôleur ou d’un template, `Cybertrain::Turbo` construit les éléments&nbsp;:
les mêmes actions.

### Diffuser depuis un job, une tâche ou un flux

Une diffusion n’a besoin d’aucune requête, donc un job peut en rendre et en
envoyer une&nbsp;:

```ruby config/app.rb (extrait)
Cybertrain::Job.handle("price_refresh") do |payload|
  item = Item.find(Cybertrain::Cast.int(payload))
  item.refresh_price!
  Cybertrain::Stream.broadcast_replace_to("prices", target: item,
                                          partial: "items/price", locals: { item: item })
end
```

Le partial est rendu par `Cybertrain::Views.render_partial`, qui rend sans
requête&nbsp;: les helpers de chemin (`item_path(item)`) fonctionnent, un
`*_url` commence par `Cybertrain.url_root`, et les helpers qui ont besoin d’une
requête (`csrf_token`, `params`, `flash`, `request_path`) lèvent `Cybertrain::Views::OutsideRequest` (voir
[Rendre hors d’une requête](template-language.md#rendering-outside-a-request)).
Un job tourne dans un processus `worker` aussi bien que dans un serveur, et
la ligne qu’il écrit atteint les pages de tous les serveurs.

## Server-Sent Events depuis JavaScript

Pour une page que Turbo ne pilote pas (un graphique, un téléscripteur),
demandez les flux en JSON. `stream_source_path` donne le chemin du point
d’entrée avec le jeton et `mode=json`, et `signed_stream_name` le jeton
seul&nbsp;:

```erb app/views/dashboards/show.html.erb (extrait)
<div id="price" data-src="<%= stream_source_path "prices", "alerts" %>"></div>
<script type="module">
  const el = document.getElementById("price");
  const source = new EventSource(el.dataset.src);
  source.addEventListener("prices", (event) => {
    const message = JSON.parse(event.data);   // {"stream":"prices","id":42,"data":"..."}
    el.textContent = JSON.parse(message.data).price;
  });
  source.addEventListener("alerts", (event) => console.log(JSON.parse(event.data).data));
</script>
```

En `mode=json`, chaque message est un événement nommé d’après son flux, dont
les données sont `{"stream": ..., "id": ..., "data": ...}` avec la charge
utile dans `data` (diffusez du JSON sous forme de String&nbsp;:
`Stream.broadcast("prices", JSON.generate({ "price" => 12.5 }))`). Dans le
`mode=raw` par défaut, la charge utile part telle quelle, comme un simple
événement `message`, ce que lit Turbo.

Le navigateur se reconnecte tout seul quand la connexion tombe, et envoie
l’id du dernier événement qu’il a vu (`Last-Event-ID`). Le point d’entrée
rejoue alors d’abord chaque message de ces flux dont l’id est plus grand et
qui est encore dans la table (dans la limite de `stream_retention`), si bien
que rien n’est perdu entre-temps. Une page absente plus longtemps devrait se
recharger. Avant l’arrivée de son premier événement, le navigateur n’a pas
d’id à envoyer&nbsp;: une connexion qui tombe dans cette fenêtre ne rejoue
rien, et ce que la page a rendu au chargement reste son état jusqu’à la
diffusion suivante. Une ligne de commentaire (`: ping`) part après 15&nbsp;secondes de
silence pour que les proxies gardent la connexion ouverte.

## WebSocket depuis JavaScript

La même URL répond à un WebSocket. Une page en tire une URL `ws://` ou
`wss://`. Passez le chemin et les jetons par des attributs `data-`, comme
ici&nbsp;: un `<%= %>` à l’intérieur d’un élément `<script>` est échappé en
HTML, et le navigateur ne le décode pas à cet endroit (`&amp;` atteindrait
le serveur).

```erb app/views/dashboards/show.html.erb (extrait)
<div id="ticker" data-src="<%= stream_source_path "prices" %>" data-alerts="<%= signed_stream_name "alerts" %>"></div>
<script type="module">
  const el = document.getElementById("ticker");
  const scheme = location.protocol === "https:" ? "wss://" : "ws://";
  const socket = new WebSocket(scheme + location.host + el.dataset.src);
  socket.addEventListener("message", (event) => {
    const message = JSON.parse(event.data);
    if (message.stream) console.log(message.stream, message.id, message.data);
  });
  socket.addEventListener("open", () => {
    socket.send(JSON.stringify({ subscribe: el.dataset.alerts }));
  });
</script>
```

Avec `mode=json`, chaque message est une trame texte qui contient la même
enveloppe `{"stream", "id", "data"}`, et la page peut changer de flux en
cours de connexion en envoyant une trame texte JSON&nbsp;:

| La page envoie | Le serveur répond |
| --- | --- |
| `{"subscribe":"<token>"}` | `{"subscribed":["prices","alerts"]}`&nbsp;: tous les flux que la connexion lit désormais |
| `{"unsubscribe":"<token>"}` | `{"unsubscribed":["alerts"]}` |
| un jeton qui ne se vérifie pas | `{"error":"bad token"}` |
| un abonnement dont les noms du jeton, ajoutés aux flux de la connexion, dépassent 64 (un flux déjà lu compte de nouveau) | `{"error":"too many streams"}`, et rien n’est ajouté |
| tout le reste | `{"error":"bad message"}` |

Une connexion en `mode=json` peut aussi s’ouvrir sans jeton et s’abonner par
message&nbsp;; celle qui ne lit toujours aucun flux au bout de 15&nbsp;secondes
est fermée (code 1008). Un WebSocket n’a pas de `Last-Event-ID`&nbsp;: pour
rattraper son retard après une reconnexion, ajoutez
`&after=<the last id you saw>` à l’URL. Le serveur envoie un ping après
chaque silence de 15&nbsp;secondes et répond aux pings&nbsp;; les trames
binaires de la page sont ignorées. Codes de fermeture&nbsp;: 1000 quand le
serveur s’arrête, 1002 pour une trame mal formée, 1007 pour un message texte
qui n’est pas de l’UTF-8 valide, 1008 pour un mauvais jeton
(et pour une page qui a plus de 64 messages en file pas encore traités,
pings et trames binaires compris), 1009 pour un message au-delà de
`stream_max_message`, 1013 quand le processus est plein ou que la page a pris
trop de retard.

## Diffuser en continu depuis une action

Une action peut garder sa propre réponse ouverte, comme le fait
`ActionController::Live` de Rails&nbsp;: `stream` exécute le bloc après
l’action, sur le thread de la connexion, et lui donne le socket sous la forme
d’un `Cybertrain::Sink`. `stream` et le `Sink` sont dans le cœur&nbsp;;
`Cybertrain::SSE`, qu’utilise l’exemple, vient avec
`require "cybertrain"` et avec `require "cybertrain/streams"`, et une
application sur `cybertrain/core` sans la ligne des flux requiert
`cybertrain/http/sse` elle-même.

```ruby app/controllers/reports_controller.rb (extrait)
def progress
  stream do |out|
    10.times do |i|
      out.write(Cybertrain::SSE.event(JSON.generate({ "done" => i * 10 }), event: "progress", id: i.to_s))
      break if out.wait_closed(1)   # vrai quand le client est parti
    end
  end
end
```

`stream(content_type: "text/event-stream", status: :ok)` répond avec
`Transfer-Encoding: chunked` et ferme la connexion quand le bloc rend la
main. `SSE.event(data, event: "", id: "", retry_ms: 0)` met en forme un
événement&nbsp;; `out.closed?` devient vrai une fois le client parti, et les
écritures suivantes ne font rien. Le bloc ne doit toucher ni à la session, ni
au flash, ni aux en-têtes&nbsp;: ils sont partis avec l’en-tête de la
réponse.

### Votre propre point d’accès SSE&nbsp;: rejouer, puis suivre

Le point d’accès `/cybertrain/stream` sert les pages. Pour un autre lecteur
(un service en amont, un écran d’exploitation avec son propre format), une
action peut servir la table elle-même&nbsp;: rejouer ce que le client a manqué
après son `Last-Event-ID`, puis continuer à lire les nouvelles lignes.
`Cybertrain::Stream` offre les quatre appels qu’il faut, qui renvoient tous
le même `Stream::Message` (`message_id`, `message_stream`,
`message_payload`)&nbsp;:

```ruby app/controllers/feeds_controller.rb (extrait)
def orders
  last = request.header("last-event-id").to_s
  cursor = last.empty? ? Cybertrain::Stream.max_id : Cybertrain::Stream.clamp_cursor(last.to_i)
  gap = !last.empty? && Cybertrain::Stream.cursor_gap?(last.to_i)
  stream do |out|
    out.write(Cybertrain::SSE.event("reload", event: "gap")) if gap
    until out.closed?
      messages = Cybertrain::Stream.messages_after(cursor)
      messages.each do |m|
        out.write(Cybertrain::SSE.event(m.message_payload, id: m.message_id.to_s)) if m.message_stream == "orders"
      end
      cursor = messages.last.message_id unless messages.empty?
      break if messages.empty? && out.wait_closed(1)
    end
  end
end
```

<!-- list: points -->
- `Stream.messages_after(cursor, limit = 100)` lit tous les flux après
  `cursor`, du plus ancien au plus récent&nbsp;: le même appel fait donc le
  rejeu et le suivi. Rappelez-le depuis le dernier id jusqu’à ce qu’il
  revienne vide, puis attendez. `Stream.replay(names, cursor)` ne lit que
  les flux nommés, filtrés en SQL.
- `Stream.max_id` est la tête, le plus grand id (0 avant la première
  diffusion). Partez de là quand le client n’envoie pas d’id.
- `Stream.clamp_cursor(cursor)` ramène à la tête un id qui la dépasse (venu
  d’une autre base, d’une base recréée, ou inventé), pour que la diffusion
  suivante parte quand même&nbsp;; tout autre id reste tel quel.
- `Stream.cursor_gap?(cursor)` vaut true quand les lignes après `cursor`
  ont déjà été supprimées (le client est resté absent plus longtemps que
  `stream_retention`) ou que l’id dépasse la tête. Le rejeu a alors un
  trou&nbsp;: demandez au client de recharger, comme le fait l’`event: gap`
  ci-dessus. Il peut répondre true pour un id jamais utilisé juste sous la
  plus ancienne ligne gardée&nbsp;: un rechargement de trop est possible, un
  trou manqué ne l’est pas. Le poller garde la ligne la plus récente quel
  que soit son âge, pour que la tête ne recule jamais.

`Stream.last_id(names)` est le plus grand id parmi les messages des flux
nommés encore présents dans la table, 0 quand il n’y en a aucun (jamais
diffusé, ou tous supprimés après `stream_retention`). Il prend un tableau,
comme `Stream.replay`. Préférez-le à `clamp_cursor` quand un client dont le
`Last-Event-ID` dépasse la tête (base recréée, ou id venu d’un autre
environnement) doit recevoir aussitôt l’état courant&nbsp;: `clamp_cursor` le
ramène à la tête de toute la table, et il ne reçoit donc rien avant la
diffusion suivante. Cela convient aux flux dont chaque message porte l’état
complet. Dans l’action ci-dessus, à la place de ses trois premières
lignes (`cursor_gap?` vaut true pour un id au-dessus de la tête&nbsp;: `gap`
est donc remis à false quand le message le plus récent est envoyé, sinon le
client serait d’abord prié de recharger)&nbsp;:

```ruby app/controllers/feeds_controller.rb (extrait)
last = request.header("last-event-id").to_s
cursor = Cybertrain::Stream.max_id
gap = !last.empty? && Cybertrain::Stream.cursor_gap?(last.to_i)
if !last.empty? && last.to_i <= cursor
  cursor = last.to_i
elsif !last.empty?
  newest = Cybertrain::Stream.last_id(["orders"])
  if newest > 0
    cursor = newest - 1   # rejouer le plus récent
    gap = false           # il porte tout l’état : pas de rechargement
  end
end
```

C’est une action ordinaire&nbsp;: authentifiez-y le client et choisissez les
flux qu’il peut lire (le jeton de flux signé appartient au point d’accès
standard). Sur MySQL, la réserve sur les transactions de [Comment une
diffusion atteint une page](#how-a-broadcast-reaches-a-page) s’applique à
cette boucle comme au poller.

## Noms de flux signés

Une page ne peut lire un flux qu’avec un jeton qui le nomme. Le jeton est
formé des noms de flux et d’une signature HMAC-SHA256 faite avec une clé
dérivée de `secret_key_base` pour les seuls flux (comme
`turbo/signed_stream_verifier_key` dans Rails), si bien qu’un jeton n’est
jamais un cookie de session valide&nbsp;; le point d’entrée vérifie la signature et ne lit ni
la session ni la base de données. C’est le modèle de Turbo&nbsp;: qui pouvait
rendre la page pouvait lire ses flux. Les jetons n’expirent pas&nbsp;;
changer `secret_key_base` (`CYBERTRAIN_SECRET_KEY_BASE`) les invalide tous,
et toutes les sessions avec eux, et une page restée ouverte à
travers ce déploiement ne reçoit plus rien (un `EventSource` tient le 403
pour définitif) jusqu’à son rechargement.

<!-- list: points -->
- Un flux propre à un utilisateur est un flux nommé d’après
  l’enregistrement de cet utilisateur, `turbo_stream_from @user`
  (`"users:7"`), rendu seulement sur les pages de cet utilisateur.
  Quiconque obtient le jeton peut lire ce flux, tant que le secret ne change
  pas.
- Le jeton voyage dans l’URL, donc le journal d’accès d’un reverse proxy
  l’enregistre. Le journal des requêtes du framework l’écrit `[FILTERED]`&nbsp;;
  désactivez la journalisation du proxy pour `/cybertrain/stream`, ou gardez
  ces journaux aussi privés que les flux.
- Un jeton invalide ou absent donne un 403 en SSE. En WebSocket, un jeton
  invalide ferme en 1008 juste après la poignée de main, et un jeton absent
  aussi sauf si la connexion est `mode=json`, qui peut s’abonner par message.
- Un nom fait de 1 à 200&nbsp;octets, sans caractère de contrôle ni
  virgule&nbsp;; un jeton porte au plus 16&nbsp;noms, une connexion au plus 64.

## Limites et réglages

Réglez-les dans `config/app.rb` (`c.stream_poll_ms = 250`)&nbsp;; le démarrage
s’arrête avec un message pour une valeur hors limites.

| Réglage | Défaut | Ce qu’il fait |
| --- | --- | --- |
| `stream_path` | `"/cybertrain/stream"` (`CYBERTRAIN_STREAM_PATH`) | Le chemin du point d’entrée&nbsp;; `""` désactive les flux |
| `stream_poll_ms` | `100` | La fréquence à laquelle chaque processus serveur lit les nouveaux messages (au moins 10) |
| `stream_retention` | `60` | Les secondes pendant lesquelles un message reste dans la table, et donc jusqu’où une reconnexion peut rattraper |
| `stream_ping_interval` | `15` | Les secondes de silence avant un ping&nbsp;; aussi le temps qu’une écriture vers un client peut attendre |
| `stream_max_connections` | `1000` | Flux ouverts par processus&nbsp;; au-delà, SSE reçoit 503 et WebSocket une fermeture en 1013 |
| `stream_max_message` | `65536` | Octets d’un message WebSocket venant de la page, fragments additionnés (fermeture en 1009 au-delà) |
| `stream_max_backlog` | `1000` | Messages en attente pour un client lent avant qu’il soit lâché (il se reconnecte et rejoue) |

Chaque flux ouvert occupe une connexion, et son green thread, tant que la
page est ouverte. Derrière nginx, l’en-tête `X-Accel-Buffering: no` de la
réponse désactive la mise en tampon&nbsp;; pour WebSocket, le proxy doit
transmettre `Upgrade` et `Connection` (Caddy et kamal-proxy le font).

## Quel processus fait quoi

<!-- list: points -->
- **`./<app> server`** fait tourner le poller et le point d’entrée,
  toujours, même avec `CYBERTRAIN_WORKER=0`&nbsp;: il livre aux navigateurs
  qu’il tient. Tant que le poller ne tourne pas, le point d’entrée répond 503
  (`stream poller is not running`)&nbsp;; `serve` le démarre avant
  d’ouvrir le port, si bien qu’un processus servi ne le montre jamais.
- **`./<app> worker`** et **`./<app> feeds`** ne servent pas de HTTP et ne
  font tourner aucun poller. Leurs diffusions sont des lignes, que les
  serveurs livrent ([Rôles des processus](background-and-operations.md#process-roles)).
- Plusieurs serveurs sur une même base livrent chacun chaque message à leurs
  propres navigateurs, dans le même ordre et avec les mêmes ids.

Tester le flux d’une page&nbsp;: [Tester les flux et les
composants](testing.md#testing-streams-and-components). La
conception&nbsp;: [docs/design.md](../design.md) D36 et D37.

## Santé des flux

Un [flux WebSocket](external-services.md#consuming-websocket-feeds) tourne
souvent dans un processus `feeds`, qui ne sert pas de HTTP&nbsp;; sa santé
passe donc par la base&nbsp;: le superviseur de chaque processus qui exécute
des flux écrit une ligne par abonnement dans `cybertrain_feeds` toutes les
`feed_status_interval` secondes (10). La table appartient au framework (créée
à la première utilisation, laissée hors de `db/schema.rb`). `GET /up` dans un
processus `server` la lit et répond `503 feed stale` quand, pour une ligne
quelconque&nbsp;:

<!-- list: points -->
- l’éditeur est périmé&nbsp;: la ligne a été écrite pour la dernière fois il
  y a plus de `health_feed_stale` secondes (180,
  `CYBERTRAIN_HEALTH_FEED_STALE`), donc le processus qui exécute le flux est
  mort, bloqué ou a perdu sa base&nbsp;; ou
- le flux est silencieux&nbsp;: la ligne est récente, mais le flux n’a ni livré
  de message ni répondu à un ping depuis aussi longtemps (un flux qui n’a
  jamais rien reçu compte depuis son démarrage).

Les deux sont vérifiés séparément, si bien qu’un éditeur vivant ne cache
jamais un flux silencieux. Seules comptent les lignes des flux auxquels
l’application est encore abonnée&nbsp;: tous les rôles exécutent le même
binaire, donc une ligne dont aucun `subscribe` n’enregistre le nom (un flux
que vous avez supprimé ou renommé) est ignorée. `health_feed_stale` doit
être supérieur à `feed_status_interval`, sans quoi chaque ligne serait
périmée entre deux écritures&nbsp;; le démarrage le refuse sinon.
`CYBERTRAIN_HEALTH_FEEDS=0` (ou `false`) désactive
ce contrôle, pour un flux légitimement calme plus longtemps que le seuil ou
un déploiement qui surveille ses flux autrement. Une table illisible laisse
`/up` à 200 et journalise une seule ligne `WARN` jusqu’à ce qu’elle soit de
nouveau lisible.

`./<app> feeds status` affiche les lignes pour un opérateur, une ligne par
flux&nbsp;:

```console
$ ./blog feeds status
trades  connected  web-1:4242  last activity 3s ago  restarts 0  updated 4s ago
```

<!-- list: points -->
- Une ligne a pour clé le seul nom du flux. Un seul processus à la fois
  exécute un flux, le détenteur du bail `feed:<name>`&nbsp;; les autres
  attendent sans se connecter ni écrire la ligne, et l’un d’eux prend le
  relais en 35 s environ quand le détenteur meurt (aussitôt quand il
  s’arrête proprement).
- Un processus `feeds` arrêté proprement (TERM ou INT&nbsp;: un
  déploiement, une réduction du nombre d’instances) supprime les lignes
  qu’il a écrites, si bien qu’un rôle arrêté exprès ne compte plus. Un
  processus qui a planté, ou qui s’est terminé après des morts répétées
  d’un flux, les laisse se périmer, et c’est ce que `/up` doit signaler.
- Un flux ajouté pendant que l’application tourne (`start_feed`) est aussi
  vérifié par les processus `server` qui s’abonnent à son nom&nbsp;:
  `subscribe` sans `start_feed` suffit. Dans les autres, `/up` ignore sa ligne et
  `feeds status` la marque `(not registered)`. `unsubscribe` supprime la ligne
  que son processus a écrite.
- Un flux que vous supprimez du code ou renommez laisse sa ligne, que `/up` ignore
  et que `feeds status` marque `(not registered)`&nbsp;; supprimez-la quand
  vous voulez (`./<app> dbconsole`, puis `DELETE FROM cybertrain_feeds WHERE
  name = 'trades';`).
- `status` n’est pas un nom de flux&nbsp;: `subscribe("status", ...)` lève
  ArgumentError, puisque `./<app> feeds status` affiche la table.
- `/up` ne redémarre rien. Kamal ne l’interroge que pour le rôle web
  pendant un déploiement, et Docker redémarre un conteneur quand son
  processus se termine, ce que fait un processus `feeds` après des morts
  répétées d’un flux&nbsp;; donnez au rôle une politique de redémarrage
  ([Rôles des processus](background-and-operations.md#process-roles)).

La conception&nbsp;: [docs/design.md](../design.md) D56.
