---
description: "Les échanges de CyberTrain : HTTP avec HttpClient (flux, gzip, SSE), flux WebSocket, e-mail envoyé avec Mailer et reçu par des boîtes aux lettres."
source_sha256: d866f340c959ba7139fe274a2b6e1ad2125e44923ac1e070d0e42756cbc0ee4f
---
# HTTP sortant, flux WebSocket et e-mail

## HTTP sortant

Une application qui appelle un autre serveur (un webhook, un webhook entrant
Slack, une API tierce) utilise `Cybertrain::HttpClient`. `require
"cybertrain"` le charge, avec la couche TLS, à travers
l’[envoyeur de télémétrie](logs-and-errors.md#error-reporting)&nbsp;; une
application sur `cybertrain/core` le requiert là où il est utilisé, ainsi que la
couche TLS dès qu’une URL est en https&nbsp;:

```ruby
require "json"
require "cybertrain/http_client"
require "cybertrain/net/tls"   # uniquement pour https:// ; lie la libssl du système

client = Cybertrain::HttpClient.new(timeout: 5, deadline: 15, max_body: 1 << 20)
begin
  res = client.post(ENV["SLACK_WEBHOOK_URL"], JSON.generate({ "text" => "Deployed" }),
                    content_type: "application/json")
  Cybertrain.logger.warn("slack answered #{res.status}") unless res.success?
rescue Cybertrain::HttpClient::Error => e
  Cybertrain.logger.warn("slack: #{e.message}")   # nomme hôte:port, jamais le chemin
end

res = client.get("https://api.example.com/v1/status", headers: { "Authorization" => "Bearer #{token}" })
res.status              # 200
res.header("ETag")      # noms dans n’importe quelle casse ; res.headers les a en minuscules
res.body                # les octets, codage chunked retiré
```

Pourquoi il existe&nbsp;: `Net::HTTP` borne chaque attente séparément mais pas
la requête entière, et se connecte à n’importe quelle adresse que désigne une
URL. `HttpClient` ajoute un délai global et refuse les destinations non
publiques&nbsp;:

- **Chaque attente est bornée.** La connexion, chaque étape de la
  poignée de main TLS, chaque lecture et chaque écriture attendent au plus
  `timeout` secondes (5 par défaut), et la requête entière au plus `deadline`
  secondes (15 par défaut). Au-delà de l’une ou l’autre,
  `HttpClient::TimeoutError`. Les lectures passent par un tampon d’octets
  alimenté par `read_nonblock`, donc les octets déjà reçus ne sont jamais
  attendus.
- **La résolution de noms n’est pas interrompue.** Le thread qui fait la
  requête attend le DNS (en général quelques millisecondes, mais un résolveur
  mort peut prendre le délai du système, environ 5&nbsp;s par tentative) pendant
  que les autres threads continuent. Le délai `deadline` compte
  ce temps mais ne peut pas l’interrompre.
- **Les destinations non publiques sont refusées** avant tout envoi&nbsp;:
  loopback (`127.0.0.0/8`, `::1`), privées (`10/8`, `172.16/12`,
  `192.168/16`, `fc00::/7`), lien local (`169.254/16`, qui inclut les services
  de métadonnées des clouds, `fe80::/10`), non spécifiées (`0.0.0.0/8`, `::`),
  multicast, broadcast, CGNAT (`100.64/10`), les plages réservées à la
  documentation et aux bancs d’essai, ainsi que les formes IPv4-mappées, NAT64
  et 6to4 de celles-ci (`Cybertrain::Net::Address.blocked_reason`). Le nom
  d’hôte est résolu une seule fois, et ce sont les adresses obtenues qui sont
  vérifiées et appelées (rien n’est résolu à nouveau), de sorte qu’un nom qui se
  résout en adresse privée (une entrée de `/etc/hosts`, un DNS rebinding) est
  refusé comme l’adresse littérale&nbsp;; le certificat TLS est tout de même
  vérifié par rapport au nom. La vérification se fait par adresse&nbsp;: une
  adresse refusée est sautée, et la requête n’échoue que lorsque toutes les
  adresses sont refusées. `HttpClient::BlockedAddressError` en donne la raison.
  Pour appeler un service de votre propre réseau, ou un serveur local dans un
  test, définissez `c.http_allow_private =
  true` dans `config/app.rb` (ou `CYBERTRAIN_HTTP_ALLOW_PRIVATE=1`), ou passez
  `allow_private: true` à `HttpClient.new`&nbsp;; laissez-le désactivé dès
  qu’une URL peut venir d’un utilisateur.
- **Chaque adresse résolue est essayée**, dans l’ordre donné par le résolveur,
  IPv6 comme IPv4&nbsp;: quand l’une refuse, est injoignable, réinitialise la
  connexion ou ne répond pas dans le délai `timeout`, la suivante est appelée,
  toutes dans le délai `deadline`, et quand toutes échouent, l’erreur de la
  dernière est levée. C’est ce qui fait fonctionner `localhost` sous macOS, où
  il se résout d’abord en `::1`, ce que refuse un serveur qui écoute sur
  `127.0.0.1`. `Cybertrain::Mailer` se connecte de la même façon.
- **Le TLS** est celui du paquet openssl&nbsp;: `VERIFY_PEER` par rapport au
  magasin de certificats du système d’exploitation (`SSL_CERT_FILE` /
  `SSL_CERT_DIR` le redirigent ailleurs&nbsp;; le client
  n’accepte pas de magasin personnalisé), vérification du nom d’hôte, SNI,
  TLS 1.2 ou plus récent. Une URL https demande un nom (ou une adresse
  IP) que le certificat mentionne&nbsp;; peu mentionnent une adresse. Sans `require
  "cybertrain/net/tls"`, une requête https lève `HttpClient::TLSError` qui le
  signale&nbsp;; `cybertrain/http_client` seul ne lie jamais libssl. Un
  [binaire statique](how-it-works.md#static-binaries) contient OpenSSL, mais lit
  toujours les certificats CA de la machine.
- **Un client de notification et d’API, pas un navigateur&nbsp;:** HTTP/1.1
  avec `Connection: close`, une connexion par requête sauf keep-alive demandé (ci-dessous), des
  redirections seulement sur demande (ci-dessous), ni proxy, ni cookies. Les réponses
  peuvent être en `Content-Length`, en chunked ou lues jusqu’à la fermeture&nbsp;;
  les en-têtes sont plafonnés à 64&nbsp;Kio et 100 lignes, le corps à
  `max_body` (1&nbsp;Mio par défaut), au-delà de quoi
  `HttpClient::TooLargeError`. Une réponse qui n’est pas du HTTP/1.x, ou qui se
  termine trop tôt, donne `HttpClient::BadResponseError`&nbsp;; une connexion
  refusée ou réinitialisée, ou un nom qui ne se résout pas,
  `HttpClient::RefusedError`. Une connexion réinitialisée ou fermée pendant la
  poignée de main TLS (un serveur qui ne parle pas TLS) donne
  `HttpClient::TLSError` («&nbsp;TLS handshake failed&nbsp;») sur toutes les
  plateformes, comme une poignée de main qu’OpenSSL rejette. Toutes sont des
  `HttpClient::Error`.
- **Chaque erreur dit jusqu’où la requête est allée**, pour un appelant qui
  doit savoir si le serveur a pu y donner suite (un paiement, un ordre).
  `e.stage` vaut `:resolve` (la résolution du nom), `:connect` (la règle
  d’adresses et la connexion TCP), `:tls` (la poignée de main), `:write`
  (l’envoi de la requête, y compris une connexion perdue en cours d’envoi)
  ou `:read` (l’attente et la lecture de la réponse). `e.sent?` n’est faux
  que pour un échec à `:resolve`, `:connect` ou `:tls` avant qu’une
  redirection ait été suivie, et c’est une garantie&nbsp;: aucun octet de la
  requête n’a été écrit, le serveur ne l’a jamais vue et la requête peut
  partir ailleurs. Vrai signifie que le serveur a pu la recevoir, en entier
  ou en partie, et y donner suite&nbsp;: interrogez-le avant de renvoyer.
  Une fois une redirection suivie, tout échec est `sent?`, un saut suivant
  refusé compris, et une `TooManyRedirectsError` ou une `Location` refusée
  est `:read`. Les classes ne changent pas&nbsp;: `rescue
  HttpClient::TimeoutError` attrape toujours une connexion qui a expiré
  (`:connect`, non envoyée) comme une réponse qui n’est jamais venue
  (`:read`, envoyée). Une erreur levée à la main sans étape est `:read` et
  `sent?`, ce qui ne promet rien.
- **Les erreurs ne contiennent jamais le chemin ni la requête**, là où une URL
  de webhook porte son secret&nbsp;: les messages ne nomment que l’hôte et le
  port. Une URL mal formée ou un en-tête contenant CR/LF est une
  `ArgumentError` qui ne la répète pas non plus. `Host`, `Connection`,
  `Content-Length`, `Transfer-Encoding`, `TE`, `Upgrade`, `Trailer`,
  `Keep-Alive` et `Proxy-Connection` appartiennent au client, et en définir un
  est une `ArgumentError`&nbsp;; `User-Agent` vaut `cybertrain/<version>` par défaut.

La requête s’exécute sur le thread appelant, un green thread comme la requête
en cours de service, donc les autres connexions continuent d’être servies
pendant qu’elle attend. La couche socket (`cybertrain/net/socket.rb`&nbsp;:
connect borné, lectures tamponnées, écritures bornées) est séparée de la couche
HTTP pour que d’autres protocoles puissent l’utiliser. La
conception&nbsp;: [docs/design.md](../design.md) D24 et D55.

### Verbes, JSON et redirections

```ruby
client = Cybertrain::HttpClient.new(timeout: 5, deadline: 15, redirects: 3)
res = client.request("PATCH", "https://api.example.com/v1/items/7",
                     body: JSON.generate({ "done" => true }), content_type: "application/json")
res = client.request("DELETE", "https://api.example.com/v1/items/7")
item = client.get("https://api.example.com/v1/items/7").json_hash   # {} quand le corps n’est pas un objet JSON
list = client.get("https://api.example.com/v1/items").json_array    # [] quand ce n’est pas un tableau JSON
```

- **`request(verb, url, body:, content_type:, headers:)`** envoie GET,
  POST, PUT, PATCH, DELETE ou HEAD&nbsp;; `get` et `post` restent les formes
  courantes. POST, PUT et PATCH portent toujours leur corps, DELETE seulement
  s’il n’est pas vide, GET et HEAD aucun (un corps y est une
  `ArgumentError`)&nbsp;; une réponse à HEAD n’a pas de corps.
  `Response#json_hash` et `#json_array` analysent le corps et renvoient `{}`
  ou `[]` pour tout autre contenu.
- **Les redirections** ne sont suivies que sur demande&nbsp;: `redirects: 3`
  suit jusqu’à trois `301`, `302`, `303`, `307` ou `308` munies d’un
  `Location` (un `Location` relatif se résout par rapport à l’URL courante),
  et la suivante lève `HttpClient::TooManyRedirectsError`. La valeur par
  défaut, `0`, renvoie une 3xx telle quelle. Chaque saut est vérifié comme le
  premier (adresses non publiques refusées), un saut de https vers http est
  une `BlockedAddressError`, une `303` (et une `301` ou `302` qui répond à un
  POST) devient un GET sans corps, et le `deadline` couvre tous les sauts
  ensemble. Les en-têtes `Authorization`, `Cookie` et `Proxy-Authorization`
  ne sont pas envoyés à une autre origine (schéma, hôte ou port), comme le
  font les navigateurs et curl. Un `Location` qui n’est pas une URL http(s)
  en ASCII simple est une `BadResponseError`.

### Keep-alive

```ruby
client = Cybertrain::HttpClient.new(timeout: 1, deadline: 1, keep_alive: true)
client.post(url, body, content_type: "application/json")   # se connecte
client.post(url, body, content_type: "application/json")   # la même connexion : ni nouvelle poignée de main TCP ni TLS
client.close                                               # ferme les connexions gardées
```

- **`keep_alive: true`** garde une connexion ouverte après une réponse et y
  envoie la requête suivante vers la même origine (schéma, hôte et
  port). La valeur par défaut, `false`, ne change pas&nbsp;: une connexion par
  requête, `Connection: close`. Une connexion n’est gardée qu’après une
  réponse HTTP/1.1 sans `Connection: close` dont le corps s’est terminé là où
  le disent son `Content-Length` ou son découpage chunked&nbsp;; un corps lu
  jusqu’à la fermeture, une redirection suivie et toute erreur la ferment.
  `pool_size:` (1 par défaut) est le nombre de connexions inactives gardées
  par origine&nbsp;; des requêtes faites en même temps depuis plusieurs threads
  en ont chacune une, et celles rendues au-delà de `pool_size` sont fermées.
- **Une connexion que le serveur a fermée** (son délai d’inactivité) est
  détectée avant l’écriture de la requête, et une nouvelle est ouverte,
  quel que soit le verbe. Si elle se ferme après l’écriture de la requête et
  avant le premier octet de la réponse, un GET ou un HEAD est renvoyé une
  fois sur une nouvelle connexion&nbsp;; un POST, PUT, PATCH ou DELETE lève
  `HttpClient::RefusedError` («&nbsp;... is not sent again&nbsp;») et n’est pas
  répété, car le serveur a pu l’exécuter. Renvoyer une telle requête est la
  décision de l’appelant.
- `timeout`, `deadline` (toute la requête, une seconde connexion comprise)
  et `max_body` gardent le sens qu’ils ont sans keep-alive. `close` ferme les
  connexions inactives et laisse le client utilisable&nbsp;; la fin du
  processus ferme celles qui restent. La conception&nbsp;:
  [docs/design.md](../design.md) D105.

### Limites pour un seul appel

`get`, `post`, `request` et `get_to_file` acceptent `timeout:` et `deadline:`
pour cet appel seulement&nbsp;: un même client, avec les connexions qu’il
garde, sert ainsi des requêtes dont le budget de temps diffère&nbsp;:

```ruby
CLIENT = Cybertrain::HttpClient.new(timeout: 5, deadline: 15, keep_alive: true, pool_size: 4)

# ends_at : l’instant où cette requête doit avoir répondu, sur l’horloge monotone
seconds = ends_at - Process.clock_gettime(Process::CLOCK_MONOTONIC)
CLIENT.post(url, body, timeout: seconds, deadline: seconds) if seconds > 0
```

- Omis (ou `nil`), ce sont les valeurs données à `new` qui s’appliquent. Une
  valeur peut être plus courte ou plus longue que celle du client&nbsp;; zéro ou
  moins lève une `ArgumentError`, comme dans `new`.
- Elles bornent l’appel, qu’il ouvre une connexion ou réutilise une connexion
  gardée. Avec `redirects:`, `deadline:` couvre tous les sauts ensemble.
- Le client n’est pas modifié&nbsp;: les threads qui le partagent peuvent donner
  chacun leurs propres valeurs.

### Réponses en flux et volumineuses

Avec un bloc, le corps n’est pas conservé&nbsp;: chaque morceau est passé au
bloc dès son arrivée (une trame chunked, jusqu’à 1&nbsp;Mio à la fois, ou ce
qu’a livré une lecture) et la `Response` revient avec un corps vide.
`max_body` ne s’applique pas alors&nbsp;; `timeout` et `deadline`, si, donc
donnez un long `deadline:` à un long flux. `get_to_file` écrit le flux dans
un fichier&nbsp;:

```ruby
client = Cybertrain::HttpClient.new(deadline: 600, redirects: 3)
client.get("https://example.com/export.ndjson") { |chunk| Importer.feed(chunk) }

res = client.get_to_file("https://example.com/dump.csv", "tmp/dump.csv")
Cybertrain.logger.info("#{res.bytes_written} bytes") if res.success?
```

- Un corps 2xx est écrit dans `path.part` au fil de son arrivée et renommé
  en `path` une fois complet, si bien qu’un téléchargement de 78&nbsp;Mo ne
  séjourne jamais en mémoire et qu’un lecteur ne voit jamais un demi-fichier.
  Tout autre statut final (une page 404, une 503) n’atteint jamais le
  disque&nbsp;: vérifiez `res.success?`, `path` reste tel quel. En cas d’erreur,
  le `.part` est supprimé. Un corps 2xx vide (un `204`) remplace bien le
  fichier par un fichier vide.
- Une exception levée par le bloc parvient telle quelle à l’appelant.

### gzip

Le client demande et décompresse les corps gzip quand le support gzip est
chargé&nbsp;: `require "cybertrain/core"` le charge (le serveur s’en sert pour
décompresser les corps de requête gzip), donc dans une application
chaque requête envoie `Accept-Encoding: gzip` (sauf si vous envoyez votre
propre en-tête `Accept-Encoding`) et un corps `Content-Encoding: gzip`
revient décompressé. Un programme qui ne requiert que
`cybertrain/http_client` ajoute `require "cybertrain/http/gzip_ffi"` (il lie
zlib)&nbsp;; sans lui, une réponse gzip est une `BadResponseError` qui nomme ce
fichier. Un corps conservé est limité par `max_body` sur le fil et une fois
décompressé (`TooLargeError` au-delà)&nbsp;; un corps en flux est décompressé
morceau par morceau, 64&nbsp;Kio au plus chacun, sans limite totale, comme un
corps en flux non compressé. Les en-têtes de la `Response` sont ceux reçus&nbsp;:
`Content-Encoding: gzip` et le `Content-Length` du fil restent alors que
`body` est le texte décompressé. Tout autre `Content-Encoding` (`br`,
`deflate`) est une `BadResponseError`&nbsp;; un corps gzip tronqué ou corrompu
en est une aussi.

### Server-Sent Events

`Cybertrain::Sse::Parser` transforme les morceaux d’une réponse
`text/event-stream` en flux en événements (il n’est pas dans
`require "cybertrain"`)&nbsp;:

```ruby
require "cybertrain/sse"

parser = Cybertrain::Sse::Parser.new
client = Cybertrain::HttpClient.new(deadline: 180)   # tout le flux doit tenir dans le deadline
client.request("POST", "https://api.example.com/v1/chat", body: payload, content_type: "application/json") do |chunk|
  parser.feed(chunk) { |event| Answer.append(event.event_data) unless event.event_data == "[DONE]" }
end
parser.finish { |event| Answer.append(event.event_data) }   # un dernier événement que le flux n’a pas terminé par une ligne vide
```

- Chaque `Sse::Event` a `event_name` (`"message"` quand le flux n’en envoie
  pas), `event_data` (les lignes `data:` jointes par un saut de ligne),
  `event_id` (le dernier `id:` envoyé par le flux, qui se reporte sur les
  événements suivants) et `event_retry_ms` (un `retry:` donné depuis
  l’événement précédent, 0 sinon).
- Le parseur suit les règles du WHATWG&nbsp;: les lignes se terminent par CR,
  LF ou CRLF, coupées n’importe où entre deux morceaux&nbsp;; une ligne qui
  commence par `:` est un commentaire&nbsp;; une ligne vide distribue
  l’événement s’il avait des données. `finish` passe au bloc un événement
  resté inachevé à la fin du flux.
- Il ne fixe aucune limite à une ligne ou à un événement&nbsp;: le `deadline`
  de la requête borne le flux dans le temps, pas en mémoire. Des morceaux
  binaires donnent un `event_data` binaire&nbsp;; fixez l’encodage vous-même.

## Consommer des flux WebSocket

Une application qui écoute un flux extérieur (cotations de marché, télémétrie
d’appareils, flux d’événements) pendant que le serveur tourne s’y abonne avec
`Cybertrain::WebSocket.subscribe`. `require "cybertrain"` ne le charge pas
(il charge le sous-système des feeds et le client HTTP, pas
`cybertrain/websocket`)&nbsp;; requérez-le là où l’abonnement est écrit,
ainsi que la couche TLS pour `wss://`. Il charge le sous-système des feeds (le
rôle `feeds`, le contrôle de santé des feeds), donc une application sur
`cybertrain/core` n’a besoin d’aucune autre ligne&nbsp;:

```ruby
# config/app.rb (ou un fichier que bin/<app>.rb requiert avant Cybertrain::Main.run)
require "json"
require "cybertrain/websocket"
require "cybertrain/net/tls"   # uniquement pour wss:// ; lie la libssl du système

Cybertrain::WebSocket.subscribe("trades", ENV["FEED_URL"],
    headers: { "Authorization" => "Bearer #{ENV["FEED_TOKEN"]}" },
    stale_after: 30)
  .on_open    { |conn| conn.send_text(JSON.generate({ "op" => "subscribe", "channel" => "trades" })) }
  .on_message { |conn, text| Cybertrain::DB.with { |c| c.execute("INSERT INTO trades(raw) VALUES (?)", [text]) } }
```

Requérir `cybertrain/websocket` enregistre les flux auprès de
`Cybertrain::Background`, que `Application#serve` démarre après le scheduler et
arrête à l’extinction&nbsp;: il n’y a donc rien à appeler. Chaque abonnement
reçoit un thread. Celui-ci se connecte, exécute `on_open` (envoyez-y votre
message d’abonnement&nbsp;: il s’exécute de nouveau après chaque reconnexion),
puis passe chaque message à `on_message` avec la `Connection` (`send_text`,
`send_binary`, `close`, et `last_opcode`, `:text` ou `:binary`). Les blocs
reçoivent leurs arguments et ne peuvent pas utiliser `self` comme abonnement&nbsp;:
le flux appelle les blocs qu’il a conservés sans changer leur `self`.

- **Quand ils s’exécutent.** Les flux démarrent quand le binaire sert, comme le
  scheduler ([Tâches de fond](background-and-operations.md#background-work))&nbsp;;
  les commandes `migrate`, `db ...`, les [tâches](background-and-operations.md#tasks) et
  `Cybertrain::Test::Client` ne les démarrent jamais. `./<app> feeds [NAME...]`
  les fait tourner dans un processus à part, tous ou ceux nommés ([Rôles des
  processus](background-and-operations.md#process-roles)). Avec
  `CYBERTRAIN_WORKER=0` (`config.worker = false`), ils ne tournent pas dans ce
  processus (ils ne démarrent tout simplement pas&nbsp;; le seul signalement est
  la ligne «&nbsp;run elsewhere&nbsp;» du scheduler, et `WebSocket.start!`
  appelé directement journalise la sienne). Avec une base de données connectée, un flux
  tourne dans un seul processus à la fois&nbsp;: les processus se partagent un
  bail par flux (`feed:<name>` dans `cybertrain_leases`, 30&nbsp;s, renouvelé
  tous les tiers de cette durée), et un processus qui ne le détient pas attend
  (pas de connexion, pas de `on_tick`, pas de ligne d’état) et reprend le flux
  quand le détenteur s’arrête ou perd le bail. Sans base de données connectée,
  chaque processus qui fait tourner des flux les fait tous tourner. Coupez les
  flux avec `CYBERTRAIN_WORKER=0` dans un processus qui ne doit pas les faire
  tourner.
  Un nom est unique (`ArgumentError`), et un flux enregistré au démarrage sans
  `on_message` fait échouer le démarrage
  avant que le port soit lié
  (`error: WebSocket subscription "trades" has no on_message`, code de
  sortie 1).
- **Ajouter et retirer en cours d’exécution.** Depuis une requête, un job ou un
  callback de flux, dans un processus où les flux tournent&nbsp;:

  ```ruby
  Cybertrain::WebSocket.subscribe("quotes", url).on_message { |conn, text| Quote.record(text) }
  Cybertrain::WebSocket.start_feed("quotes")   # true when it started here
  # ... later
  Cybertrain::WebSocket.unsubscribe("quotes")
  ```

  `start_feed` démarre un flux abonné après le démarrage du serveur. Il répond
  `false`, sans rien démarrer, quand le flux a déjà été démarré ou que les flux
  ne tournent pas dans ce processus (`CYBERTRAIN_WORKER=0`, une tâche, un test
  avant `start!`), et lève `ArgumentError` pour un nom inconnu ou un flux sans
  `on_message`. `unsubscribe` ferme la connexion (1000), attend au plus 2
  secondes le thread du flux, remet le bail du flux à un processus en attente,
  supprime sa ligne d’état et libère le nom&nbsp;; il répond `false` quand aucun
  flux ne porte ce nom. Appelé dans un callback du flux lui-même, il rend la main
  aussitôt, et le flux se termine après ce callback. Ne l’appelez pas dans une
  transaction de base de données. Les deux ne changent que ce processus&nbsp;:
  pour ajouter ou retirer un flux partout, appelez-les dans chaque processus qui
  fait tourner des flux (par exemple un `on_tick` qui lit la liste des flux dans
  une table).
- **Options.** `headers:` (en-têtes supplémentaires de la poignée de main),
  `timeout:` (5 secondes par attente pendant la connexion et par écriture),
  `max_message:` (1&nbsp;Mio&nbsp;; un message plus grand ferme la connexion
  avec 1009), `ping_interval:` (15) et `stale_after:` (45), et
  `allow_private:` (comme pour `HttpClient`, ci-dessous).
- **Attente et reconnexion.** Après tout échec, le thread attend
  `min(60, 2 ** (attempt - 1))` secondes, avec 20&nbsp;% de gigue dans un sens
  ou dans l’autre&nbsp;: 1, 2, 4, ... 60. Une connexion qui a duré 60 secondes
  repart de 1. Chaque attente est bornée. `WebSocket.stop!` rend la main en
  2 secondes environ, quoi que fassent les serveurs&nbsp;: il attend au plus
  2 secondes pour l’ensemble des threads, un flux connecté envoie une fermeture
  (1000) et attend au plus 1 seconde la réponse du serveur, et le `connected?`
  de chaque flux est faux dès qu’il a rendu la main (un thread encore en train
  de fermer termine de lui-même).
- **Silence.** Un flux peut devenir muet sans jamais fermer la connexion&nbsp;:
  le thread envoie donc un ping après `ping_interval` secondes sans aucune
  trame (puis une fois par intervalle), et quand aucune trame, pong compris,
  n’est arrivée depuis `stale_after` secondes, il ferme la connexion et se
  reconnecte. `stale_after` doit être supérieur à `ping_interval`, qui doit
  valoir au moins 1 (`ArgumentError` levée par `subscribe`).
- **Erreurs dans vos blocs.** Une exception dans `on_message` est journalisée
  et la connexion reste ouverte. Une exception dans `on_open` est journalisée,
  et la connexion est fermée puis retentée, puisqu’un flux qui ne s’est pas
  abonné ne sert à rien.
- **Minuteries.** `.on_tick(seconds) { |conn| ... }` exécute un bloc toutes
  les `seconds` (un Integer, au moins 1) sur le thread du flux, entre ses
  attentes d’une seconde, que le flux soit connecté ou non&nbsp;: `conn` est la
  `Connection` tant qu’il est connecté et `nil` sinon, donc testez-le. Le
  premier appel a lieu `seconds` après le démarrage du flux&nbsp;; une
  exception est journalisée et le flux continue. Le travail qui appartient
  au flux (écrire chaque seconde ce que `on_message` a accumulé en mémoire,
  clore une bougie d’une minute) va ici, sans verrou ni tâche planifiée. Un
  seul `on_tick` par abonnement.

  ```ruby
  BUFFER = Array.new(0) { "" }   # une constante : les blocs ne voient pas les variables locales

  Cybertrain::WebSocket.subscribe("trades", ENV["FEED_URL"])
    .on_message { |conn, text| BUFFER << text }
    .on_tick(1) { |conn| Trades.flush(BUFFER) }   # le code de l’app : un INSERT du lot, puis BUFFER.clear
  ```
- **Envoyer depuis ailleurs.** La `Connection` n’est valide que pendant le
  callback. Un job, une requête ou une tâche planifiée envoie avec
  `Cybertrain::WebSocket.send_text(name, text, wait: 5)` ou `send_binary`.
  Seul le thread du flux utilise la connexion&nbsp;: l’appel le réveille, lui
  remet le message et attend au plus `wait` secondes&nbsp;; quand il revient,
  la trame a été écrite sur la connexion, ce qui ne dit pas que le serveur
  l’a lue ou acceptée. Dans les callbacks du flux lui-même, l’écriture est
  immédiate.

  ```ruby
  # app/jobs/place_order_job.rb
  class PlaceOrderJob < ApplicationJob
    retry_on Cybertrain::WebSocket::OutboxFullError, wait: 5, attempts: 3

    def perform(message)
      Cybertrain::WebSocket.send_text("orders", message, wait: 3)
    end
  end
  ```

  Cela ne marche que dans le processus qui fait tourner le flux&nbsp;: une
  requête dans un `server` avec `CYBERTRAIN_WORKER=0` n’atteint pas un flux
  d’un processus `feeds`. Quand le flux n’est pas connecté, ou ne tourne pas
  ici, une `ClosedError` est levée aussitôt et dit lequel des deux. Rien n’est
  gardé pour la connexion suivante, car un ordre en retard peut être pire
  qu’une erreur&nbsp;; pour renvoyer quelque chose après une reconnexion,
  gardez-le vous-même et envoyez-le depuis `on_open`. Une erreur dont `sent?`
  est faux (`stage` `:connect` ou `:queue`) garantit que le message n’a pas
  été envoyé et ne le sera pas&nbsp;: le flux n’y est pas arrivé à temps
  (`TimeoutError`), la connexion s’est terminée avant ou le flux a été retiré
  (`ClosedError`), ou 64 messages attendent déjà (`OutboxFullError`). Si `sent?` est vrai, l’écriture
  avait commencé et le serveur a peut-être le message&nbsp;: demandez-le-lui
  avant de renvoyer. Deux flux dont les callbacks s’envoient des messages
  l’un à l’autre attendent jusqu’à épuisement de `wait`, et un appel dans une
  transaction la garde ouverte pendant ce temps.
- **Redémarrages.** Un thread superviseur vérifie chaque seconde que le
  thread de chaque flux est vivant. Un thread qui s’est terminé malgré tout
  (une exception qui n’est pas une `StandardError`, ou le runtime qui l’a
  tué) est journalisé (`ERROR [feed:trades] WebSocket "trades" thread ended:
  ...`) et redémarré après `min(30, 2 ** restarts)` secondes, avec une ligne
  `WARN`&nbsp;; sa connexion ouverte est d’abord fermée. Le compteur de
  redémarrages ne se remet jamais à zéro, si bien qu’après cinq redémarrages
  l’attente reste de 30 secondes. Dans un processus `feeds`, un flux qui
  meurt encore après `feed_restart_limit` redémarrages (10,
  `CYBERTRAIN_FEED_RESTART_LIMIT`) en `feed_restart_window` secondes (600,
  `CYBERTRAIN_FEED_RESTART_WINDOW`) met fin au processus&nbsp;: `FATAL feed
  trades restarted 10 times in 600 s; exiting`, puis tous les flux sont
  arrêtés et le processus se termine avec le statut 1, pour que le
  `restart: unless-stopped` de Docker ou le `Restart=always` de systemd en
  démarre un nouveau. Un `server` qui exécute des flux ne se termine jamais à
  cause d’eux&nbsp;: il continue de les redémarrer, et `/up` signale
  `feed stale`. Une erreur dans le superviseur lui-même (une base disparue
  pendant qu’il écrivait les lignes d’état) est journalisée et la
  supervision continue.
- **Ce qui est journalisé.**

  | Quand | Niveau | Ligne |
  | --- | --- | --- |
  | démarrage | INFO | `WebSocket started: trades (wss://feed.example.com:443)` |
  | retrait | INFO | `WebSocket removed: trades` |
  | connecté | INFO | `WebSocket "trades" connected to feed.example.com:443` |
  | déconnecté | WARN | `WebSocket "trades" disconnected: Cybertrain::WebSocket::ClosedError: feed.example.com:443: closed by the server (1001) (retry in 2s)` |
  | silencieux | WARN | `WebSocket "trades" silent for 45s; reconnecting` |
  | un bloc a levé une exception | ERROR | `WebSocket "trades" on_message failed: KeyError: ...` (ou `on_open`) |

  Le chemin et la chaîne de requête ne sont jamais journalisés ni placés dans
  un message d’erreur&nbsp;: ils portent souvent un jeton. Toutes les lignes
  sauf les deux premières sont journalisées sur le thread du flux et portent
  l’étiquette `[feed:trades]`&nbsp;; un bloc qui lève, la fin du thread et
  l’abandon du processus `feeds` sont aussi
  [signalés](logs-and-errors.md#error-reporting).
- **Erreurs.** Toutes sont des `Cybertrain::WebSocket::Error`, avec seulement
  l’hôte et le port dans le message. Une fois la poignée de main faite, une
  connexion perdue ou une fermeture par le serveur est une `ClosedError`
  (`close_code`, `close_reason`&nbsp;; une réinitialisation ou une fin sans
  trame de fermeture donne 1006)&nbsp;; une écriture qui expire ou échoue en TLS
  reste une `TimeoutError` ou une `TLSError`. Pendant la connexion, c’est
  `RefusedError`, `TimeoutError`, `TLSError`, `BlockedAddressError` (une adresse
  non publique, refusée par défaut exactement comme dans
  [HTTP sortant](#outbound-http), avec le même réglage `allow_private:` et
  `http_allow_private`) ou `HandshakeError` (pas une 101, un
  `Sec-WebSocket-Accept` erroné, ou un serveur qui répond avec une extension ou
  un sous-protocole). `ProtocolError` (le serveur a enfreint le format des
  trames&nbsp;; le client envoie 1002), sa sous-classe `InvalidTextError` (un
  message texte, ou le motif d’une fermeture, n’est pas de l’UTF-8
  valide&nbsp;; le client envoie 1007) et `TooLargeError` peuvent survenir à
  tout moment. Chacune a `stage` et `sent?` comme les `HttpClient::Error`
  ([HTTP sortant](#outbound-http))&nbsp;: pour `Client.connect`, la poignée de
  main tient lieu de requête (`:write` pendant son envoi, `:read` pendant
  l’attente de la 101)&nbsp;; un `send_text`, `send_binary` ou `send_ping`
  dont l’écriture échoue est `:write` et `sent?` (une partie de la trame a pu
  partir), et un appel sur une connexion déjà fermée est une `ClosedError` à
  `:connect`, non envoyée. Ce que lève `receive` est `:read`.
  `send_text` avec des octets qui ne sont pas de l’UTF-8 valide lève
  `ArgumentError`&nbsp;: rien n’est envoyé et la connexion reste ouverte
  (`send_binary` envoie n’importe quels octets). Un flux dont le serveur envoie
  du texte qui n’est pas de l’UTF-8 (Latin-1, Shift_JIS) est déconnecté avec
  1007 et se reconnecte, à chaque fois&nbsp;; un tel serveur doit envoyer des
  messages binaires.
- **Santé.** `Cybertrain::WebSocket.feed_status("trades")` renvoie un
  `Status`&nbsp;: `connected?`, `last_message_at` (secondes epoch, 0 avant le
  premier message), `reconnects`, `restarts` (par le superviseur) et
  `thread_alive?`, lus l’un après l’autre, pas comme un seul
  instantané&nbsp;; `connected?` devient vrai quand la connexion est établie,
  avant que `on_open` ne se soit exécuté. Le superviseur écrit aussi l’état
  de chaque flux dans la base toutes les `feed_status_interval` secondes
  (10), ce que lisent `GET /up` et `./<app> feeds status`, dans ce processus
  ou dans un autre&nbsp;: [Santé des flux](realtime.md#feed-health).
- **Gardez `on_message` court.** Le thread attend avec `wait_readable` ou
  `sleep`, donc un flux muet n’occupe pas de worker OS pendant qu’il attend,
  et un résolveur mort non plus (voir «&nbsp;La résolution de noms n’est pas
  interrompue&nbsp;» dans [HTTP sortant](#outbound-http)). Une requête SQLite
  dans `on_message` peut en occuper un pendant la lecture des lignes qui suivent
  la première, comme dans une tâche planifiée ([Tâches
  de fond](background-and-operations.md#background-work)). Les messages d’un flux
  sont traités un par un&nbsp;: un message lent retarde les suivants. Pour un flux
  chargé, insérez une petite ligne, ou rassemblez les messages en mémoire et
  écrivez-les par lots depuis une tâche `Scheduler.every`.
- **Non développé.** Les extensions (`permessage-deflate`) et les
  sous-protocoles ne sont pas négociés. Il n’y a ni proxy, ni redirections, ni
  cookies, ni enregistrement automatique des messages (les navigateurs ont
  leur propre point d’entrée&nbsp;: [Temps réel](realtime.md)). On ne peut pas envoyer depuis un
  processus sur un flux qu’un autre fait tourner.

Pour une seule connexion sans la boucle de reconnexion (un script, une lecture
ponctuelle), utilisez le client synchrone&nbsp;:

```ruby
require "cybertrain/websocket"
require "cybertrain/net/tls"   # uniquement pour wss://

client = Cybertrain::WebSocket::Client.connect("wss://feed.example.com/v1", timeout: 5)
client.send_text("hello")
msg = client.receive(10)      # attend 10 s au plus ; nil si rien n’est arrivé
msg.ws_opcode                 # :text ou :binary
msg.ws_data                   # les octets
client.close
```

La conception&nbsp;: [docs/design.md](../design.md) D33 et D56.

## Envoyer des e-mails

`Cybertrain::Mailer` envoie des e-mails, en texte brut ou avec une partie
HTML, via un serveur SMTP (le serveur de soumission de votre fournisseur, ou
un relais local), tout de suite (`deliver`) ou depuis un job
(`deliver_later`, ci-dessous). `require "cybertrain"` le charge&nbsp;; une
application sur `cybertrain/core`, ou un programme sans le framework, requiert
`cybertrain/mailer` (qui n’a pas besoin de base de données&nbsp;:
`deliver_later` est dans `cybertrain/mailer/later`, qui charge aussi les jobs).
Le dialogue SMTP est celui du `Net::SMTP` de Spinel (le paquet `net` livré
avec le compilateur), qui lie la libssl du système&nbsp;: les deux modes TLS
ne demandent donc aucun autre require&nbsp;:

```ruby
require "cybertrain/mailer"

# Réglages issus de CYBERTRAIN_SMTP_HOST, _PORT, _USER, _PASSWORD, _FROM, _TLS :
begin
  Cybertrain::Mailer.deliver(to: user.email, subject: "Welcome", body: "Hello #{user.name},\n...")
rescue Cybertrain::Mailer::Error => e
  Cybertrain.logger.warn("mail: #{e.message}")   # ne contient jamais ni le mot de passe ni une adresse
end

# Ou des réglages explicites, sans passer par Config :
mailer = Cybertrain::Mailer.new(host: "smtp.example.com", port: 587, tls: "starttls",
                                user: "app", password: ENV["SMTP_PASSWORD"].to_s,
                                from: "noreply@example.com", timeout: 10, deadline: 60)
mailer.deliver(to: "a@example.com, b@example.com", subject: "Report", body: report)
```

| Variable | Attribut | Par défaut |
| --- | --- | --- |
| `CYBERTRAIN_SMTP_HOST` | `smtp_host` | `""` (`Mailer.new` lève `ArgumentError` tant qu’il n’est pas défini&nbsp;; en développement, les e-mails vont plutôt [dans le journal](#mail-in-the-log-in-development)) |
| `CYBERTRAIN_SMTP_PORT` | `smtp_port` | `0`&nbsp;: 587 pour `starttls`, 465 pour `tls`, 25 pour `none` |
| `CYBERTRAIN_SMTP_USER` | `smtp_user` | `""`&nbsp;: pas d’AUTH |
| `CYBERTRAIN_SMTP_PASSWORD` | `smtp_password` | `""` (secret) |
| `CYBERTRAIN_SMTP_FROM` | `smtp_from` | `""` |
| `CYBERTRAIN_SMTP_TLS` | `smtp_tls` | `"starttls"`&nbsp;; `tls` ou `none` |

- **Modes TLS.** `starttls` se connecte en clair, exige que le serveur propose
  STARTTLS (sinon `Mailer::TLSError`) et passe en TLS avant de dire quoi que ce
  soit d’autre&nbsp;; les octets que le serveur envoie en clair après sa
  réponse à STARTTLS ne sont jamais lus comme des réponses (la poignée de main
  échoue dessus, `Mailer::TLSError`). `tls` parle TLS dès le premier octet (port 465). Les
  deux vérifient le certificat par rapport à `host` comme le fait le client HTTP
  (donnez un nom d’hôte, pas une adresse IP). `none` est du texte
  en clair, pour un relais sur la même machine ou un serveur de test&nbsp;: avec
  un utilisateur configuré, il refuse (`Mailer::InsecureError`, avant de se
  connecter) sauf si l’hôte se résout en une adresse de loopback, et
  n’appelle alors que ses adresses de loopback.
- **Le mot de passe n’est jamais journalisé ni affiché.** Il n’apparaît ni dans
  la bannière de démarrage, ni dans `help`, ni dans le journal, ni dans aucun
  message d’erreur&nbsp;; il n’est envoyé qu’à l’intérieur de la commande AUTH
  PLAIN, par TLS (ou vers le loopback). Ne faites pas de `p` ni d’`inspect` sur
  un `Mailer` ou sur le `Config`, qui le contiennent.
- **Chaque attente est bornée**, comme dans [HTTP sortant](#outbound-http)&nbsp;:
  la connexion, chaque étape TLS et chaque réponse attendent au plus `timeout`
  secondes (10 par défaut), la remise entière au plus `deadline` secondes
  (60 par défaut), sinon `Mailer::TimeoutError`. La résolution de noms bloque
  le thread appelant.
- **Le dialogue&nbsp;:** le message d’accueil 220, `EHLO` (le nom est
  `helo:`, `localhost` par défaut), `STARTTLS` puis de nouveau `EHLO`,
  `AUTH PLAIN` quand un utilisateur est défini (le serveur doit proposer
  PLAIN), `MAIL FROM`, un `RCPT TO` par destinataire, `DATA`, `QUIT`. Une
  réponse avec un autre code est une `Mailer::RejectedError` dont le
  `smtp_code` est celui du serveur (421, 535, 550, ...) et dont le message
  contient le serveur, l’étape et le code
  (`smtp.example.com:465: RCPT TO rejected with 550`). La valeur de retour
  est la réponse du serveur au message (`"250 2.0.0 Ok: queued
  as ..."`).
- **Le message d’une erreur ne contient aucune adresse.** C’est le message que
  conservent les journaux, le `last_error` d’un job et les rapports
  d’erreur&nbsp;: aucune `Mailer::Error` n’y nomme donc l’expéditeur ni un
  destinataire. Une `RejectedError` donne les détails dans ses lecteurs, et là
  seulement&nbsp;: `smtp_step` (`"AUTH"`, `"MAIL FROM"`, `"RCPT TO"`,
  `"DATA"`, ...), `smtp_reply` (le texte du serveur, qui cite souvent
  l’adresse) et `smtp_recipient` (l’adresse refusée, `""` quand l’étape n’est
  pas `RCPT TO`). Ne journalisez les deux derniers que là où une adresse peut
  être conservée.
- **Le message&nbsp;:** `Date`, `From`, `To`, `Subject`, `MIME-Version: 1.0`,
  `Content-Type: text/plain; charset=UTF-8` (pour un message HTML, voir
  plus bas). Un sujet non ASCII est encodé selon
  la RFC 2047 (`=?UTF-8?B?...?=`, découpé entre les caractères). Les fins de
  ligne du corps deviennent CRLF et les lignes qui commencent par `.` sont
  protégées par dot-stuffing. Son `Content-Transfer-Encoding` est `7bit` pour
  l’ASCII, `8bit` (avec `MAIL FROM
  ... BODY=8BITMIME`) pour l’UTF-8 quand le serveur annonce 8BITMIME, et
  `base64` sinon ou quand une ligne dépasse 998 octets. Aucun `Message-ID`
  n’est ajouté (les serveurs de soumission en ajoutent un).
- **Ce qui est refusé** avec une `ArgumentError`, avant la connexion&nbsp;: une
  adresse qui n’est ni un simple `local@domain` en ASCII (pas de `<>`,
  d’espaces, de virgules, de guillemets, de CR ni de LF&nbsp;; au plus 254
  octets) ni `Name <local@domain>` ([noms affichés](#cc-bcc-display-names-interceptors-and-previews)), un sujet contenant CR, LF ou NUL (injection d’en-têtes) ou
  de plus de 998 octets, un corps qui n’est pas de l’UTF-8 valide ou contient un
  NUL, plus de 100 destinataires. `to:` prend une adresse ou plusieurs séparées
  par des virgules.
- **Mailers&nbsp;:** une classe de mailer dans `app/mailers` ([Classes de mailer](#mailer-classes),
  plus bas) ou un module dont la méthode renvoie un
  `Cybertrain::MailMessage.new(to:, subject:, body:, html:, from:)`&nbsp;: les
  deux se lisent comme dans Rails, `PasswordsMailer.reset(user, url).deliver_later`
  met le courriel en file, `deliver_now` l’envoie aussitôt. `cybertrain/mailer`
  charge `MailMessage` avec `deliver_now`&nbsp;; `deliver_later` vient avec
  `cybertrain/mailer/later`. `cybertrain generate authentication` écrit
  le module `PasswordsMailer` ([Réinitialisation du mot de passe](authentication.md#password-reset)&nbsp;;
  avec `--confirmable` aussi `ConfirmationsMailer`) et ajoute les lignes
  `cybertrain/mailer` et `cybertrain/mailer/later`, avec `cybertrain/jobs` et
  `cybertrain/rate_limit`, à `bin/<app>.rb` et `bin/db.rb`.
- **Pas encore&nbsp;:** AUTH LOGIN/CRAM-MD5, les adresses SMTPUTF8, le
  pipelining. `deliver` s’exécute sur le thread
  appelant, un green thread comme une requête.

### Les e-mails dans le journal, en développement

En développement, sans `CYBERTRAIN_SMTP_HOST` ni méthode d’envoi choisie, un
e-mail est écrit dans le journal au lieu d’être envoyé. On peut ainsi suivre
le lien qu’il contient avant d’avoir un serveur SMTP&nbsp;:

```text sortie — ./blog server
2026-11-14T09:30:01.204Z INFO [mail] Mail logged, not sent (mail_delivery_method :log)
2026-11-14T09:30:01.204Z INFO [mail] From: app@example.com
2026-11-14T09:30:01.204Z INFO [mail] To: ada@example.com
2026-11-14T09:30:01.204Z INFO [mail] Subject: Reset your password
2026-11-14T09:30:01.204Z INFO [mail] Body:
2026-11-14T09:30:01.204Z INFO [mail] Choose a new password:
2026-11-14T09:30:01.204Z INFO [mail] http://localhost:3000/passwords/eyJfY3Qi/edit
```

Chaque ligne du corps en texte est une ligne du journal, y compris avec
`c.log_format = :json`&nbsp;; pour un e-mail sans corps en texte, c’est le HTML
qui est écrit. Cc, Bcc, ainsi que le nom, le type et la taille de chaque pièce
jointe, s’il y en a, ont aussi leur ligne. Ces lignes sont au niveau `info`&nbsp;:
avec un `log_level` plus élevé, rien n’est écrit, bien que l’envoi réussisse.

- **Le message est vérifié comme pour un envoi**&nbsp;: il lui faut donc
  toujours un expéditeur, le `default from:` d’un mailer ou
  `CYBERTRAIN_SMTP_FROM`.
- **Avec un hôte, le développement envoie.** Pour écrire quand même dans le
  journal, choisissez la méthode&nbsp;: `CYBERTRAIN_MAIL_DELIVERY_METHOD=log`,
  ou `Cybertrain.config.mail_delivery_method = :log`. Si `:smtp` est choisi,
  l’absence d’hôte est une erreur en développement aussi.
- **Développement et test seulement.** Ces lignes contiennent des liens de
  connexion et de réinitialisation&nbsp;: dans tout autre environnement, `:log`
  arrête le démarrage (`error: mail_delivery_method :log is for development and
  test only ...`), et sans hôte rien n’est envoyé ni écrit&nbsp;: `Mailer.new`
  lève une exception. Avec un DSN de télémétrie et `telemetry_logs` activé, le
  développement envoie aussi ces lignes, liens compris, au collecteur
  ([Journaux, traces et profils](logs-and-errors.md#logs-traces-and-profiles)).
- `deliver_later`, les intercepteurs et les observateurs fonctionnent comme
  pour un envoi&nbsp;; `Mailer.deliver` renvoie `Mailer::LOGGED_REPLY`.

### Mail HTML

```ruby
html = Cybertrain::Views.render_mail("mail/welcome", user: user)   # app/views/mail/_welcome.html.erb
Cybertrain::Mailer.deliver(to: user.email, subject: "Welcome", body: "Welcome, #{user.name}!\n", html: html)
```

- Avec `html:`, le message est `multipart/alternative`&nbsp;: la partie texte
  (`body:`) d’abord, puis la partie HTML, chacune en `charset=UTF-8` et en
  base64 (si bien qu’aucune règle de longueur de ligne ni de dot-stuffing ne
  s’applique), entre des délimiteurs aléatoires. Les logiciels de messagerie
  affichent le HTML et se rabattent sur le texte. Sans `html:`, le message
  est le texte brut décrit plus haut, inchangé.
- `Views.render_mail(name, locals)` rend le partiel
  (`app/views/mail/_welcome.html.erb`) hors d’une requête, à l’intérieur de
  `app/views/layouts/mail.html.erb` quand ce layout existe et seul sinon&nbsp;;
  `Views.render_partial` le rend sans layout. Les valeurs sont échappées en
  HTML comme dans une page. Une partie texte peut aussi venir d’un
  partiel&nbsp;: rendez-le vous-même et passez-le comme `body:` (il affiche
  ses valeurs avec `<%== %>`, puisque `<%= %>` échappe).

### Envoyer plus tard

```ruby
Cybertrain::Mailer.deliver_later(to: user.email, subject: "Welcome", body: text, html: html)
```

`deliver_later` demande `require "cybertrain/mailer/later"` (ou
`require "cybertrain"`) dans `bin/<app>.rb` et `bin/db.rb`. Il prend les
arguments de `deliver`, les vérifie tout de suite
(une adresse ou un sujet refusé lève une exception ici et rien n’est mis en
file) et met en file le job intégré `"cybertrain mail"` avec le message
terminé&nbsp;; un thread de jobs
([Tâches de fond](background-and-operations.md#background-work)) l’envoie
avec les réglages SMTP en vigueur à ce moment-là. Rendez les corps avant
l’appel&nbsp;: le job n’a pas de contexte de vue. Il renvoie l’id du job.

- **Nouvelles tentatives.** Un délai dépassé, une connexion refusée ou une
  réponse `4xx` (greylisting, `421`, `452`) est réessayé 60 secondes plus
  tard, jusqu’à 5 tentatives, puis la ligne passe à `failed`. Une réponse
  `5xx` (une adresse qui n’existe pas, une connexion refusée) abandonne la
  ligne tout de suite&nbsp;: réessayer ne changerait pas la réponse.
- **Toute autre erreur met aussitôt la ligne en échec**, comme dans un job sans
  `retry_on`&nbsp;: une erreur de configuration (pas de `CYBERTRAIN_SMTP_HOST`, pas
  d’expéditeur), ou une exception de l’action du mailer ou de ses vues. Rien n’a été
  envoyé. Lisez `./<app> jobs list failed`, corrigez la cause, et `./<app> jobs retry ID`
  remet le courriel en file (il en va de même pour un échec d’authentification `535`,
  qui se trouve sous `jobs list discarded`).
- **Un message, tous les destinataires.** Un message à plusieurs
  destinataires est une seule transaction SMTP&nbsp;: quand le serveur refuse
  l’un d’eux avec une `5xx`, tout le job est abandonné et les autres ne le
  reçoivent pas non plus. Mettez en file un message par destinataire quand
  ils ne doivent pas dépendre les uns des autres.
- **Le message reste dans la base** (la charge utile de la ligne du job,
  affichée sur la page des jobs) jusqu’à ce que le job ait tourné, et aussi
  longtemps que la ligne terminée est conservée.
  D’un courriel de [classe de mailer](#mailer-classes), seuls les arguments y restent.
- Enregistrer ce job signifie que chaque processus qui exécute des jobs
  démarre ses threads de jobs, même dans une application sans classe de job
  à elle.

### Classes de mailer

Un mailer s’écrit comme dans Rails&nbsp;: une classe sous `app/mailers` dont les
méthodes publiques sont ses actions, chacune finissant par `mail`, et une vue
par action sous `app/views/<mailer>/`. `cybertrain generate mailer user welcome`
en écrit une avec ses vues, son test et son aperçu, l’`ApplicationMailer` et les layouts de
mailer quand ils manquent, et ajoute `require "cybertrain/mailer"` et
`require "cybertrain/mailer/later"` à `bin/<app>.rb` et `bin/db.rb`&nbsp;:

```ruby
# app/mailers/application_mailer.rb
class ApplicationMailer < ActionMailer::Base
  default from: "notifications@example.com"
  layout "mailer"
end

# app/mailers/user_mailer.rb
class UserMailer < ApplicationMailer
  def welcome(user)
    @user = user
    @url = "https://example.com/login"
    mail(to: user.email_address, subject: "Welcome to My Site")
  end

  def digest
    @user = params[:user]
    return if @user.unsubscribed   # pas de courriel : le livrer n’envoie rien

    mail(to: @user.email_address)
  end
end

UserMailer.welcome(user).deliver_later
UserMailer.with(user: user).digest.deliver_later(wait: 1.hour, queue: :low)
UserMailer.welcome(user).deliver_now
```

- **Les vues.** `mail` rend `app/views/user_mailer/welcome.html.erb` et
  `welcome.text.erb` avec les variables d’instance de l’action&nbsp;: les deux
  font un message `multipart/alternative`, une seule fait cette partie
  seule, aucune lève `Cybertrain::Template::MissingTemplate`. Chacune est
  enveloppée dans le layout de la classe (`layout "mailer"`&nbsp;:
  `app/views/layouts/mailer.html.erb` et `mailer.text.erb`, chacun quand il
  existe&nbsp;; `layout false` pour aucun). Une vue et un layout `.text.erb`
  affichent `<%= %>` sans échappement, comme Rails traite le text/plain&nbsp;;
  ceux en HTML échappent. Les vues sont rendues hors d’une requête&nbsp;: les
  helpers de route marchent dans les vues et dans les actions, et un `*_url`
  commence par `Cybertrain.url_root`&nbsp;: réglez-le dans `config/app.rb`
  (`http://localhost:3000` sinon). Les helpers liés à la requête (`params`,
  `flash`, `current_page?`, `csrf_meta_tags`, ...) lèvent
  `Views::OutsideRequest`. `t(".greeting")` dans une vue lit
  `user_mailer.welcome.greeting`.
- **`mail(to:, subject:, from:, cc:, bcc:, reply_to:, body:, content_type:, template_name:, template_path:)`.**
  Une option d’adresse prend une String, avec des virgules entre plusieurs
  adresses, ou un Array. Un sujet omis est celui du dictionnaire,
  `user_mailer.welcome.subject`, sinon le nom de l’action mis en forme lisible
  («&nbsp;Welcome&nbsp;»)&nbsp;; `default_i18n_subject(name: @user.name)` est ce
  texte avec des valeurs. Un expéditeur omis est le `default from:` de la classe,
  sinon `CYBERTRAIN_SMTP_FROM`. `body:` donne le texte et ne lit aucune vue&nbsp;;
  avec `content_type: "text/html"`, c’est la partie HTML. Toute autre clé est un
  en-tête ([En-têtes, valeurs par défaut et callbacks](#headers-defaults-and-callbacks)).
- **Les parties une à une.** Avec un bloc, le mail a les parties que nomme le
  bloc, chacune avec le texte de son bloc ou la vue de l’action&nbsp;:

  ```ruby
  mail(to: @user.email_address, subject: "Your report") do |format|
    format.html { render "report", layout: "plain" }
    format.text { render plain: "Open the HTML part." }
  end
  ```

  La partie texte vient en premier dans le message, quel que soit l’ordre ici.
- **L’action s’exécute quand le courriel est lu ou envoyé.** `UserMailer.welcome(user)`
  ne fait que garder ses arguments. `deliver_now`, ou un lecteur comme `mail.subject`,
  exécute l’action et rend les vues. Une action qui retourne avant `mail` donne un
  courriel qui n’est jamais envoyé.
- **`deliver_later` met en file les arguments**, et le job exécute l’action&nbsp;: il
  retrouve chaque enregistrement et rend ce qui est alors enregistré, dans la locale du
  `deliver_later`. Les arguments sont ceux qu’un job accepte
  ([Classes de jobs](background-and-operations.md#job-classes)). Il prend `wait:`,
  `wait_until:`, `queue:` et `priority:`. Un courriel déjà lu y lève une
  `RuntimeError`, car un changement fait dessus serait perdu.
- **Lire un courriel.** Les noms sont ceux du gem mail de Rails&nbsp;: `mail.subject`,
  `mail.to`, `cc`, `bcc`, `from` et `reply_to` (des Arrays d’adresses seules),
  `mail.body.encoded`, `mail.html_part.body`, `mail.text_part`, `mail["X-Shop"]` et
  `mail.attachments`. Les lecteurs `mail_` de `Cybertrain::MailMessage` répondent les
  champs en String&nbsp;: `mail_to`, `mail_body`, `mail_html`.
- **`with(params)`** donne à l’action des `params` (un Hash à clés Symbol&nbsp;:
  `params[:user]`). Les paramètres d’une action peuvent avoir des valeurs par
  défaut, des mots-clés, `*` et `**`
  (`def welcome(user, greeting = "Hi", copy: false)`). `&` et `...` sont
  refusés, puisque gen écrit les méthodes de classe qui les transmettent.
- **Ce que fait gen.** Rails répond à `UserMailer.welcome` par
  `method_missing`&nbsp;; ici, `spin run gen`
  lit `app/mailers` comme du texte ([Ce que lit le générateur](how-it-works.md#what-the-generator-reads)) et écrit `gen/mailers.rb`&nbsp;: pour chaque
  classe, les méthodes de classe `UserMailer.welcome(...)` et
  `UserMailer.with(...)`, les répertoires des vues, le layout, les valeurs par défaut, les callbacks autour de chaque action et les variables d’instance que lisent les vues. Une action ne peut pas porter
  le nom d’une méthode de `Cybertrain::Mailer::Base` (`mail`, `params`,
  `attachments`, ...&nbsp;; gen dit laquelle). Un module de mailer, comme le
  `PasswordsMailer` généré, se charge comme avant.

### En-têtes, valeurs par défaut et callbacks

```ruby
# app/mailers/thread_mailer.rb
class ThreadMailer < ApplicationMailer
  default reply_to: -> { "reply+#{@comment.token}@example.com" }, "X-Entity" => "comment"

  before_action :load_comment
  after_action :thread_headers
  rescue_from ActiveRecord::RecordNotFound, with: :gone
  helper_method :unsubscribe_url

  def created
    mail(to: params[:user].email_address)
  end

  private

  def load_comment
    @comment = Comment.find(params[:comment_id])
  end

  def thread_headers
    headers["Message-ID"] = "comment-#{@comment.id}@example.com"
    headers["References"] = "post-#{@comment.post_id}@example.com"
    headers["List-Unsubscribe"] = "<#{unsubscribe_url}>"
    headers["List-Unsubscribe-Post"] = "List-Unsubscribe=One-Click"
  end

  def unsubscribe_url = unsubscription_url(params[:user].unsubscribe_token)

  def gone(error)
    Rails.logger.info("no mail: #{error.message}")
  end
end
```

- **En-têtes.** `headers["Name"] = value` en pose un, `headers("Name" => value)`
  plusieurs, et `mail(..., "Name" => value)` aussi&nbsp;; `nil` le retire. Cela
  marche avant et après `mail`. `Message-ID`, `In-Reply-To` et `References`
  prennent des ids avec ou sans leurs `<>`, `Date` prend un `Time`, et
  `Return-Path` est l’expéditeur qui reçoit les retours. Une valeur avec un saut
  de ligne est refusée (`ArgumentError`), si bien qu’un en-tête n’en ajoute jamais
  un autre&nbsp;; `Content-Type` et les autres en-têtes que décident les parties le
  sont aussi. Une seconde valeur pour un nom remplace la première. Sans
  `Message-ID` de votre part, le serveur de mail en ajoute un. `Mailer.deliver` et
  `Mailer.deliver_later` prennent aussi `headers:`.
- **`default`** donne à chaque mail de la classe et de ses sous-classes ce que son
  `mail` ne donne pas&nbsp;: toute option ou tout en-tête, par une valeur ou par une
  lambda, exécutée dans le mailer pour chaque mail. `mail(from: nil)` écarte la
  valeur par défaut.
- **Callbacks.** `before_action`, `after_action` et `around_action` prennent le nom
  d’une méthode ou un bloc, avec `only:`, `except:`, `if:` et `unless:`, et
  `skip_before_action` et ses semblables en écartent un. Ils s’exécutent dans
  l’ordre de Rails&nbsp;: les `after_action` du dernier déclaré au premier. Un
  `before_action` dont le `mail` rend une vue termine là l’action, et aucun
  `after_action` ne s’exécute&nbsp;; avec `mail(body: ...)`, l’action continue.
- **`rescue_from`** prend une erreur de l’action, de ses callbacks ou des vues, par
  une méthode ou un bloc. La dernière ligne déclarée qui correspond est utilisée.
  Le mail n’est alors pas envoyé, sauf si `mail` l’avait construit. Une erreur de
  l’envoi y arrive aussi, dans `deliver_now` et dans le job, de même qu’un
  enregistrement que le job ne trouve pas (`ActiveJob::DeserializationError`).
- **`before_deliver`**, `around_deliver` et `after_deliver` s’exécutent autour de
  l’envoi, par le nom d’une méthode ou un bloc, avec `if:` et `unless:`. `throw :abort`
  dans un `before_deliver` laisse le courriel non envoyé.
  `message.perform_deliveries = false` le fait depuis n’importe où dans le mailer, et
  `ActionMailer::Base.perform_deliveries = false` pour tout courriel construit ensuite.
- **`helper_method`** rend les méthodes du mailer appelables dans ses vues. Tout
  module de `app/helpers` y est sans ligne `helper`.
- **`layout`** prend aussi le nom d’une méthode en Symbol, ou une lambda.
  **`append_view_path "app/views/mailers"`** ajoute un répertoire de `app/views` où
  chercher les vues et les layouts, et `prepend_view_path` un répertoire où
  chercher en premier.
- Les **concerns** de `app/mailers/concerns` contiennent tout cela dans
  `included do`, et des méthodes de classe dans `class_methods do`.
- gen lit ces lignes comme du texte&nbsp;; ce qu’elles nomment s’écrit donc en
  toutes lettres&nbsp;: les noms des en-têtes, les conditions des callbacks, le
  répertoire. Il s’arrête avec le fichier et la ligne à celle qu’il ne sait pas lire
  (`default HEADERS`).

### Pièces jointes

```ruby
def invoice(order)
  attachments["invoice.pdf"] = File.binread("storage/invoices/#{order.id}.pdf")
  attachments.attach("event.ics", ics_text, mime_type: "text/calendar")
  attachments.inline["logo.png"] = File.binread("app/assets/images/logo.png")
  @logo = attachments["logo.png"].url   # "cid:logo.png", pour <img src="<%= @logo %>">
  mail(to: order.email, subject: "Your invoice")
end
```

- Un message avec pièces jointes est `multipart/mixed`&nbsp;: le texte (ou le
  `multipart/alternative` du texte et du HTML) d’abord, puis chaque fichier
  en base64 avec son `Content-Type` (d’après l’extension&nbsp;: `pdf`, `png`,
  `jpg`, `csv`, `zip`, `ics`, ... et `application/octet-stream` pour toute
  autre&nbsp;; `attach(..., mime_type:)` en nomme une autre) et un
  `Content-Disposition: attachment` qui le nomme (codé en RFC 2231 quand le
  nom n’est pas de l’ASCII simple). Un fichier de même nom remplace le
  premier.
- Un fichier en ligne va avec la partie HTML dans un `multipart/related`,
  avec `Content-ID: <logo.png>`&nbsp;; le HTML l’affiche comme `cid:logo.png`.
  Son nom est son Content-ID, il ne peut donc contenir que des lettres, des
  chiffres et `._-+`.
- Un nom de fichier est refusé (`ArgumentError`) quand il est vide, de plus
  de 255 octets, pas en UTF-8, ou contient un caractère de contrôle, `/` ou
  `\`.
- Les fichiers d’une classe de mailer sont faits dans le job. Le `deliver_later` d’un
  `MailMessage` construit à la main les garde dans la charge utile du job, codés en
  base64, aussi longtemps que la ligne est conservée.
- `Mailer.deliver_message(message)` envoie un `MailMessage` construit à la
  main avec `attachments:` (un Array de `Cybertrain::Mailer::Attachment`).

Les tests lisent les fichiers d’un courriel avec `mail.attachments`
(`attachments.first.filename`, `attachments["terms.pdf"].decoded`) et comptent les
courriels en file avec `assert_enqueued_emails`
([Tester les courriels](testing.md#testing-mail)).

### Cc, Bcc, noms affichés, intercepteurs et aperçus

```ruby
mail(to: email_address_with_name(@user.email, @user.name),   # "Ada Lovelace <ada@example.com>"
     cc: "team@example.com", bcc: "audit@example.com",
     reply_to: "Help Desk <help@example.com>", subject: "Welcome")

class SandboxEmailInterceptor          # bin/<app>.rb, below require_relative "../gen/app"
  def self.delivering_email(message)
    message.to = ["sandbox@example.com"]
    message.cc = nil
    message.bcc = nil
  end
end
ActionMailer::Base.register_interceptor(SandboxEmailInterceptor) unless Cybertrain.config.production?
```

- `mail`, `Mailer.deliver`, `deliver_later` et `MailMessage.new` prennent
  `cc:`, `bcc:` et `reply_to:` comme `to:`&nbsp;: une adresse ou plusieurs
  séparées par des virgules. Chaque adresse To, Cc et Bcc reçoit un
  `RCPT TO` (100 au plus en tout)&nbsp;; les en-têtes `Cc` et `Reply-To` sont
  écrits, `Bcc` jamais. Un message peut n’avoir que des destinataires Bcc
  (il n’a alors pas d’en-tête `To`).
- Toute adresse peut porter un nom affiché&nbsp;: `Ada Lovelace
  <ada@example.com>`, ou `"Lovelace, Ada" <ada@example.com>` quand le nom
  contient une virgule ou un autre caractère spécial.
  `email_address_with_name(address, name)` (dans un mailer, et
  `Cybertrain::Mailer.email_address_with_name`) l’écrit en mettant le nom
  entre guillemets si besoin. Un nom non ASCII est encodé RFC 2047 dans
  l’en-tête&nbsp;; l’enveloppe SMTP prend l’adresse nue. Un nom ne peut
  contenir ni CR, ni LF, ni NUL, ni dépasser 200 octets.
- `register_interceptor(klass)` appelle `klass.delivering_email(message)` avant chaque
  envoi (`deliver_now`, le job de `deliver_later` et les envois de test), et
  `register_observer(klass)` appelle `klass.delivered_email(message)` après. Un
  intercepteur peut changer les adresses et le sujet, `mail_body` et `mail_html`, poser
  un en-tête (`message["X-Env"] = "staging"`), ou mettre
  `message.perform_deliveries = false` pour ne rien envoyer. Enregistrez-les une fois,
  au démarrage. Sans classe de mailer, ce sont
  `Cybertrain::Mailer.register_interceptor` et `register_observer`.
- **Aperçus.** Une classe de `test/mailers/previews`, ou d’un de ses répertoires, dont
  les méthodes publiques répondent un courriel est un aperçu, comme dans Rails&nbsp;:

  ```ruby
  # test/mailers/previews/user_mailer_preview.rb
  class UserMailerPreview < ActionMailer::Preview
    def welcome
      UserMailer.welcome(User.first)
    end
  end
  ```

  En développement, `/cybertrain/mailers` les liste et
  `/cybertrain/mailers/user_mailer/welcome` montre les en-têtes, la partie
  HTML et la partie texte. `spin run gen` lit les fichiers (les
  méthodes publiques sans paramètres avant `private`) et écrit les
  enregistrements à la fin de `gen/mailers.rb`. Les pages ne sont servies
  qu’en développement&nbsp;; ailleurs le chemin est une route ordinaire. Le
  chemin de Rails est `/rails/mailers`, et Rails propose aussi un sélecteur
  de partie et de langue, que cette page n’a pas.

La conception&nbsp;: [docs/design.md](../design.md) D27, D57, D98, D156, D292 et D293.

## Recevoir des e-mails

La réception d’e-mails est le paquet spin
[cybertrain-mailbox](https://github.com/saeki-mototsune/cybertrain-mailbox).
Ajoutez-le à l’application et lancez les générateurs qu’il apporte&nbsp;:

```sh
cybertrain spin add cybertrain-mailbox --git https://github.com/saeki-mototsune/cybertrain-mailbox --ref v0.1.0
cybertrain generate active_storage    # the raw messages are blobs
cybertrain generate action_mailbox    # Rails' table, app/mailboxes/application_mailbox.rb
cybertrain generate mailbox support
cybertrain db migrate
```

`action_mailbox` et `mailbox` ajoutent aussi `require
"cybertrain/generator/mailbox"` à `bin/gen.rb`, ligne avec laquelle `spin run
gen` écrit `gen/mailboxes.rb` à partir de `app/mailboxes`. Si vous écrivez les
mailboxes à la main, ajoutez cette ligne vous-même, sous `require
"cybertrain/generator"`. Les programmes de `bin/` n’ont besoin d’aucune
ligne&nbsp;: `gen/app.rb` requiert `cybertrain/mailbox`.

```ruby
# app/mailboxes/application_mailbox.rb
class ApplicationMailbox < Cybertrain::Mailbox::Base
  routing /^support@/i => :support
  routing "billing@example.com" => :billing
  routing all: :inbox
end

# app/mailboxes/support_mailbox.rb
class SupportMailbox < ApplicationMailbox
  before_processing :require_customer

  def process
    customer = Customer.find_by(email: mail.from.first)
    Ticket.create!(customer_id: customer.id, title: mail.subject, body: mail.decoded)
  end

  def require_customer
    return if Customer.where(email: mail.from.first).exists?

    bounce_with Cybertrain::MailMessage.new(to: mail.from.first, from: "support@example.com",
                                            subject: "Unknown sender", body: "Sign up first.")
  end
end
```

```ruby
# test/mailboxes/support_mailbox_test.rb
inbound = receive_inbound_email_from_mail(to: "support@example.com", from: "ann@example.com",
                                          subject: "Help", body: "It broke.")
assert inbound.delivered?
```

Le parcours d’Action Mailbox, sur la table de Rails
`action_mailbox_inbound_emails` avec le message brut dans sa pièce jointe
Active Storage `raw_email`&nbsp;: une base de données écrite par l’Action
Mailbox de Rails se lit telle quelle.

- Un serveur de courrier relaie chaque message vers
  `POST /rails/action_mailbox/relay/inbound_emails`, l’ingress relay de
  Rails&nbsp;: HTTP Basic `actionmailbox` et le mot de passe de
  `CYBERTRAIN_INBOUND_EMAIL_PASSWORD` (`c.inbound_email_password`), le corps
  étant le message (`Content-Type: message/rfc822`). La commande relay de
  Rails fonctionne avec lui, comme tout MTA capable de poster un message
  (Postfix avec curl, le transfert brut d’un service de courrier). Sans
  mot de passe, le chemin répond 404. Un message déjà reçu (même
  Message-ID et même somme de contrôle) reçoit 204 sans être stocké de
  nouveau.
- Le message est stocké `pending` et routé par une tâche
  (`./<app> worker`, ou les fils de tâches du serveur)&nbsp;: la première
  ligne `routing` dont la Regexp correspond à l’un de ses destinataires
  (To, Cc, Bcc, X-Original-To, Delivered-To), dont la String lui est égale
  sans tenir compte de la casse, ou `all:`, désigne la mailbox. Ses
  méthodes `before_processing` s’exécutent, puis `process`, puis ses
  méthodes `after_processing`. Le message finit `delivered`&nbsp;; `bounced`
  après `bounce_with` (qui envoie la réponse plus tard) ou `bounced!`, ce
  qui arrête le traitement quand un callback l’appelle&nbsp;; `failed`
  quand aucune route ne correspond ou que quelque chose lève une exception.
- `mail` est un `Cybertrain::InboundMail`&nbsp;: `from`, `to`, `cc`,
  `recipients`, `subject`, `message_id`, `date`, `text_part`,
  `html_part`, `attachments` (`filename`, `mime_type`, `decoded`),
  `decoded`. Les parties texte et les sujets sont en UTF-8 quand leur
  charset est UTF-8, US-ASCII, ISO-8859-1, windows-1252, ISO-2022-JP,
  Shift_JIS (lu comme Windows-31J) ou EUC-JP&nbsp;; tout autre (EUC-KR,
  GB2312, ...) reste en octets et `converted?` répond false. Un message
  fait au plus 25 Mio.
- `receive_inbound_email_from_mail` et `receive_inbound_email_from_source`
  stockent et routent un message aussitôt, dans le test, comme les
  helpers de Rails avec leurs tâches exécutées.
- Non proposés (pour l’instant)&nbsp;: le routage par une lambda ou un nom
  de méthode, les ingress SendGrid, Mailgun, Mandrill et Postmark,
  l’incinération (les lignes et les messages bruts restent jusqu’à leur
  suppression&nbsp;; `inbound_email.destroy` en supprime un),
  around_processing et les pages du conductor.

Pour lire un message qui arrive à l’application par une autre voie, requérez
`cybertrain/inbound_mail` et appelez `Cybertrain::InboundMail.parse(bytes)`. Il
faut là aussi le paquet, mais pas la ligne de `bin/gen.rb`.

Sans cette ligne, gen s’arrête, et n’écrit rien, sur un fichier Ruby de
`app/mailboxes` et sur une tâche dont le `retry_on` ou le `discard_on` nomme `Cybertrain::InboundMail::TooLarge` ou
`Cybertrain::Mailbox::RoutingError`. Le message contient la commande qui ajoute
le paquet&nbsp;:

```text
app/mailboxes: needs require "cybertrain/generator/mailbox" in bin/gen.rb, from the package cybertrain-mailbox (cybertrain spin add cybertrain-mailbox --git https://github.com/saeki-mototsune/cybertrain-mailbox --ref v0.1.0)
```

La conception&nbsp;: [docs/design.md](../design.md) D169, D170 et D268.
