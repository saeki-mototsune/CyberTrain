---
description: "Agents IA et autres programmes appellent les actions de votre app au nom d’un utilisateur : agent: true, un jeton par programme, MCP, OpenAPI et un journal."
source_sha256: dd3402402ba778e4e40a58d647199401437b73bbfc453adfbc7993b4120b9730
---
# Agents IA et autres programmes

Un agent IA, un script ou un autre service peut appeler les actions que votre
application a déjà, comme l’un de ses utilisateurs. Vous marquez une route
avec `agent: true`, un utilisateur émet un jeton, et le programme l’envoie
avec chaque requête, en simple HTTP ou comme client MCP. Cette page décrit la
mise en place, ce qu’un programme peut envoyer et ce qu’il reçoit, la connexion
d’un agent IA, les jetons, et le journal de ce que les programmes ont fait.

## Mise en place

Il vous faut une application avec la connexion qu’écrit `cybertrain generate
authentication` ([Authentification](authentication.md)). Si la vôtre n’en a pas,
ajoutez-la d’abord&nbsp;:

```shell terminal — blog/
cybertrain spin add cybertrain-authentication --git https://github.com/saeki-mototsune/cybertrain-authentication --ref v0.1.5
cybertrain generate authentication
```

L’exemple est un blog avec un
scaffold d’articles, dont `Article` exige un titre et un texte d’au moins dix
caractères.

L’accès des agents est le paquet spin
[cybertrain-agent](https://github.com/saeki-mototsune/cybertrain-agent). Ajoutez-le
à l’application et lancez le générateur qu’il apporte&nbsp;:

```shell terminal — blog/
cybertrain spin add cybertrain-agent --git https://github.com/saeki-mototsune/cybertrain-agent --ref v0.1.5
cybertrain generate agent_tokens
```

Ouvrez ensuite une ressource aux programmes&nbsp;:

```ruby config/routes.rb (extrait)
  resources :articles, agent: true
```

```shell terminal — blog/
cybertrain db migrate
cybertrain server
```

Connectez-vous, ouvrez `/account/agent_tokens` (la page de compte y mène),
donnez un nom au jeton et saisissez votre mot de passe. La page n’affiche le
jeton qu’une fois. Copiez-le, et créez un article avec&nbsp;:

```console terminal — n’importe quel répertoire
$ export TOKEN=ctat_...
$ curl -i http://127.0.0.1:3000/articles -H "Authorization: Bearer $TOKEN" \
    -H "Content-Type: application/json" \
    -d '{"article":{"title":"From a program","body":"Written with a token."}}'
HTTP/1.1 201 Created
Location: /articles/1
Content-Type: application/json; charset=utf-8

{"id":1,"title":"From a program","body":"Written with a token."}
```

Le `create` du scaffold a répondu par une redirection, comme il le fait pour
un navigateur, et le framework en a fait ce 201. Le contrôleur n’a pas changé.
Pour offrir la même chose à Claude Code ou à un autre agent, voyez [Connecter un
agent IA](#connecting-an-ai-agent).

### Ce qu’écrit le générateur

- Deux tables, `agent_tokens` et `agent_events`, avec leurs modèles.
- La page `/account/agent_tokens`, ses trois routes en tête de
  `config/routes.rb` et un lien vers elle sur la page de compte&nbsp;; les
  tâches `agent_token:issue`, `:list`, `:revoke` et `:prune`.
- Dans votre concern `Authentication`, une ligne dans `resume_session` et la
  méthode `resume_agent`. Elles font du propriétaire du jeton le
  `@current_user`.
- Dans votre `app/models/user.rb`, un callback qui met fin aux jetons d’un
  utilisateur avec son mot de passe. Des commentaires dans les contrôleurs du
  compte et des mots de passe et dans `lib/tasks/user.rake` le disent aussi.
- `require "cybertrain/agent"` dans `bin/<app>.rb` et `bin/db.rb`
  ([Sous-systèmes](how-it-works.md#subsystems)). `require "cybertrain"` et
  `require "cybertrain/mysql"` ne le chargent pas&nbsp;: la ligne est donc
  nécessaire à côté d’eux aussi.
- `require "cybertrain/generator/agent"` dans `bin/gen.rb`, avec quoi `spin run
  gen` écrit `gen/agent.rb` à partir des routes qui ont `agent:`.
- Des tests.

Relancez-le et rien ne change. Un fichier que vous avez modifié reste tel quel
et son diff s’affiche, sauf avec `--force`. Quand le concern ou le modèle
`User` n’a pas de place pour ses lignes, la commande les affiche et sort avec
1&nbsp;: ajoutez-les à la main, car sans elles les programmes sont refusés, ou
les jetons survivent au mot de passe. Elle n’écrit rien quand un de vos
contrôleurs définit `agent_request?` ou `agent_user_id`, que les contrôleurs
du framework possèdent&nbsp;: renommez d’abord les vôtres.

## Ce qu’un programme peut appeler

Rien, tant qu’une route ne le dit pas. `agent:` est une option de `resources`
et `resource`&nbsp;:

```ruby config/routes.rb (extrait)
  resources :articles, agent: true                                 # index, show, create, update
  resources :tags,     agent: [:index, :show]                      # ces deux-là
  resources :drafts,   agent: [:index, :show, :update, :destroy]   # une suppression seulement si elle est nommée
```

Chaque action ouverte ainsi est un *outil* qui porte un nom, employé par les
agents, le journal et le document OpenAPI&nbsp;:

| Action | Requête | Outil |
| --- | --- | --- |
| `index` | `GET /articles` | `articles_list` |
| `show` | `GET /articles/1` | `articles_get` |
| `create` | `POST /articles` | `articles_create` |
| `update` | `PATCH /articles/1` (ou `PUT`) | `articles_update` |
| `destroy` | `DELETE /articles/1` | `articles_delete` |

Un espace de noms, ou le `as:` d’un `scope`, se place devant&nbsp;:
`admin_articles_list`. Une ressource imbriquée ne reprend pas le `agent:` de
son parent. Donnez-lui le sien&nbsp;; ses outils portent son propre nom
(`comments_list`).

Une requête avec un jeton reçoit un 404 de tout le reste de
l’application&nbsp;:

<!-- list: points -->
- une action qu’aucun `agent:` ne nomme. `agent: true` laisse `destroy` de
  côté&nbsp;;
- les formulaires, `new` et `edit`&nbsp;: en nommer un est une erreur&nbsp;;
- les routes écrites avec `get`, `post`, `member` ou `collection`, qui n’ont
  pas de `agent:`&nbsp;;
- la page des jetons eux-mêmes, si bien qu’un programme ne peut pas s’émettre
  un jeton&nbsp;;
- les fichiers de `public/`, le contrôle de santé et le point d’accès temps
  réel.

### Qui est le programme

Le programme agit comme le propriétaire du jeton. Chaque `before_action`
s’exécute comme pour le navigateur de cet utilisateur, avec le même
`@current_user`&nbsp;: `require_authentication`, `require_admin` et les
vôtres. Les callbacks, les validations et `rate_limit` s’exécutent aussi. Il
n’y a pas de second jeu de règles à tenir à jour.

La session du navigateur ne joue aucun rôle. Un cookie envoyé avec un jeton
est ignoré, l’action voit une session vide, et les cookies qu’elle pose sont
écartés. C’est aussi pourquoi il n’y a pas de contrôle CSRF. Dans un
contrôleur, `agent_request?` distingue les deux sortes de requêtes.

## Ce qu’un programme peut envoyer

Une écriture prend un corps JSON avec `Content-Type: application/json`, dans
la forme qu’envoie votre formulaire&nbsp;: `{"article": {"title": "..."}}`.
`spin run gen` lit les noms dans le `permit` ou l’`expect` de l’action, et les
types dans la table&nbsp;:

```ruby app/controllers/articles_controller.rb (extrait)
  def article_params
    params.expect(article: [:title, :body])
  end
```

Les arguments sont vérifiés avant que l’action s’exécute. Une valeur du
mauvais type, un nom non permis et `null` sont refusés&nbsp;:

```console terminal — n’importe quel répertoire
$ curl http://127.0.0.1:3000/articles -H "Authorization: Bearer $TOKEN" \
    -H "Content-Type: application/json" -d '{"article":{"title":5,"author":"x"}}'
{"error":"title must be a string; author is not an argument of this tool","errors":{"title":["must be a string"],"author":["is not an argument of this tool"]}}
```

<!-- list: points -->
- Pour vider une colonne qui peut être NULL, envoyez une chaîne vide, comme le
  fait un formulaire.
- Les enregistrements imbriqués sont une liste (`"comments_attributes":
  [{"body": "..."}]`) pour un `has_many`, un objet pour un `has_one`. Une
  liste vide ne change rien.
- Un `_destroy` imbriqué, ou une liste d’ids qui supprimerait les
  enregistrements qu’elle omet, n’est un argument que si le `:destroy` de la
  ressource est ouvert aussi.
- Un fichier attaché ne peut pas être envoyé. Il ne figure pas parmi les
  arguments.
- Un nom omis n’arrive pas à l’action. Une action écrite pour un formulaire
  complet peut y lire un vide (une liste d’ids de membres, une case à cocher),
  si bien qu’un programme qui met à jour un champ peut en vider un autre.

Qu’une valeur soit présente et assez longue reste l’affaire du modèle, et les
messages sont les siens.

### Les arguments d’une liste

`index` prend ce que son propre corps lit par `params[:name]`,
`params["name"]`, `params.fetch(:name)` ou `params.expect(:name)`, et `page`
quand il appelle `params.page_number`. Ce sont des chaînes facultatives dans la
requête (`GET /articles?page=2`). Tout autre nom donne un 422, si bien qu’un
filtre mal orthographié n’est pas ignoré en silence.

Seules ces écritures sont trouvées. Un filtre lu par `params.permit(:q)`, ou
dans une méthode privée, est inconnu de gen, et un programme qui l’envoie
reçoit le 422&nbsp;: lisez-le par `params[:q]` dans l’action.

Un `params[:name]` dans `create` ou `update` n’est pas trouvé de cette façon.
Mettez le nom dans un `permit`, sinon le programme ne peut pas l’envoyer.

### Ce que gen refuse

gen lit le `permit` dans l’action, ou dans une méthode que l’action appelle.
Il ne devine jamais. Quand il ne peut pas dire quels noms une action prend, il
s’arrête avec le fichier et la ligne&nbsp;:

```text
app/controllers/articles_controller.rb:58: permit is given a constant (FIELDS); gen reads literal names, key: :name, key: [] and key: [...]
```

Seules les actions ouvertes par `agent:` sont lues. Voici les cas
courants&nbsp;:

| gen trouve | Écrivez plutôt |
| --- | --- |
| `permit!` | les noms&nbsp;: `permit(:title, :body)` |
| `permit(FIELDS)`, `permit(*FIELDS)` | les noms, écrits en toutes lettres |
| `permit(:title, :body).except(:body)`, ou `slice` et consorts | un `permit` de ce que prend l’action |
| un `permit` sous un `if`, ou après `&&` | un seul `permit` pour tous, et un `before_action` qui refuse |
| deux `permit` différents dans une même action | une seule liste |
| une liste d’enregistrements qui n’est pas celle d’un `has_many`, `meta: [[:source]]` | `meta: [:source]`, pour un seul objet |
| une valeur lue à la main, `params[:article][:title]` | le nom dans le `permit`, et la valeur prise dans ce qu’il renvoie |
| `params` remis entier à un autre objet, sans `permit` en vue | `params.expect(article: [...])`, et passez cela |
| un nom permis que le chemin a aussi (`:id`) | retirez-le du `permit` |
| un `permit` dans un `before_action`, ou à deux méthodes de là | dans l’action, ou dans une méthode qu’elle appelle elle-même |

Une action qui ne peut pas s’écrire ainsi reste fermée&nbsp;: laissez-la hors
de `agent:`.

gen s’arrête aussi à une route qui a `agent:` quand `bin/gen.rb` n’a pas la ligne
du paquet, et à cette ligne quand l’application n’a pas le paquet. Rien n’est
alors écrit, et chaque message donne la commande qui ajoute le paquet&nbsp;:

```text
config/routes.rb: agent: needs require "cybertrain/generator/agent" in bin/gen.rb, from the package cybertrain-agent (cybertrain spin add cybertrain-agent --git https://github.com/saeki-mototsune/cybertrain-agent --ref v0.1.5)
bin/gen.rb: require "cybertrain/generator/agent" needs the package cybertrain-agent (cybertrain spin add cybertrain-agent --git https://github.com/saeki-mototsune/cybertrain-agent --ref v0.1.5)
```

Le second vient de `cybertrain gen` et de `cybertrain check`. `spin run gen`
compile d’abord `bin/gen.rb`, et le compilateur s’arrête sur `cannot load such
file -- cybertrain/generator/agent`.

## Ce que reçoit un programme

Une action écrite pour un navigateur répond par des redirections et des pages.
Le framework lit ce qui s’est passé, dans l’action et dans son enregistrement,
et répond par un statut et du JSON&nbsp;:

| Ce qui s’est passé | Réponse |
| --- | --- |
| L’action a rendu son propre JSON | Ce JSON, avec son statut |
| `index` ou `show` n’a pas de JSON | 200 et la page en HTML, sans le layout |
| `create` a enregistré | 201 avec l’`id` et les colonnes envoyées, et `Location` |
| `update` a enregistré | 200 avec l’`id` et les colonnes envoyées |
| `create` ou `update` s’est terminé sans JSON, et son enregistrement n’est pas dans `@article` | 200 avec un `message`&nbsp;: rien ne confirme l’enregistrement |
| Une écriture n’a pas de format pour un programme (seulement `format.turbo_stream`), et son enregistrement ne montre aucune sauvegarde | 406 avec un `error`&nbsp;: les changements ont pu être enregistrés |
| `destroy` a supprimé l’enregistrement | 204 |
| Les arguments ont été refusés, l’enregistrement a des erreurs, n’a pas été enregistré ou est toujours là après `destroy`, ou l’action a posé `flash[:alert]` | 422 |
| Un `before_action` a redirigé | 403, avec le `flash[:alert]` pour message |
| Un `before_action` a répondu 403 ou 404 | Le même statut |
| Aucun outil ne répond à la requête | 404 |
| Un `rate_limit` est atteint, même s’il redirige, ou une limite du jeton | 429 avec `Retry-After` |
| Un jeton `ctat_` non valide | 401 avec `WWW-Authenticate` |
| Le corps n’est pas du JSON | 400, ou 415 pour un autre `Content-Type` |
| L’action a levé une exception | 500, signalée comme toute autre ([Rapports d’erreur](logs-and-errors.md#error-reporting)) |

Un `destroy` qui marque seulement l’enregistrement comme supprimé donne un 204
s’il passe par `save` ou `update`. Après `update_columns` ou `update_all`, la
réponse est 422 `The record is still there`.

Une requête sans jeton est celle d’un navigateur, comme avant&nbsp;: une page
publique répond 200, une page derrière la connexion 303 vers `/session/new`,
et une écriture 403 `Invalid authenticity token`.

Un échec dit dans `error` ce qui n’a pas marché. S’il concerne des arguments
précis, `errors` contient leurs messages&nbsp;:

```json
{"error":"Title can't be blank; Body is too short (minimum is 10 characters)","errors":{"title":["can't be blank"],"body":["is too short (minimum is 10 characters)"]}}
```

### Répondre aux lectures en JSON

Un agent sait lire le HTML d’une page, mais un programme veut des champs.
Ajoutez `format.json` à `index` et `show`&nbsp;:

```ruby app/controllers/articles_controller.rb (extrait)
  def index
    @articles = Article.all.to_a
    respond_to do |format|
      format.html
      format.json { render json: @articles.map(&:as_json) }
    end
  end
```

Le framework ne choisit pas les colonnes à votre place&nbsp;: une colonne que
l’on peut écrire n’est pas toujours une colonne que l’on peut lire.
`as_json(only: [...])` les choisit ([Formats et
respond_to](requests.md#formats-and-respond_to)).

### Refuser dans un before_action

Une redirection depuis le corps de l’action est la forme d’un succès. Une
action qui refuse ainsi, sans message, est annoncée comme faite&nbsp;:

```ruby app/controllers/articles_controller.rb (extrait)
  def update
    return redirect_to(articles_path) if @article.title == "Locked"   # un programme reçoit 200
```

Refusez dans un `before_action`. Une redirection y vaut un 403&nbsp;:

```ruby app/controllers/articles_controller.rb (extrait)
  before_action :require_editor, only: [:update]

  private

  def require_editor
    return if @current_user.admin?

    flash[:alert] = "Only an admin edits articles."
    redirect_to articles_path, status: :see_other
  end
```

```json
{"error":"Only an admin edits articles."}
```

Dans l’action elle-même, `flash[:alert]` avant la redirection suffit&nbsp;:
c’est un 422 avec son texte.

L’enregistrement est trouvé par son nom&nbsp;: `@article` dans
`ArticlesController`, ou le nom sous lequel se trouve le `permit`. Quand une
action garde son enregistrement ailleurs, ses erreurs ne peuvent pas être lues
et rien ne montre s’il a été enregistré. La réponse est un 200 qui le dit, et
le journal porte `unconfirmed`&nbsp;:

```json
{"message":"The action finished, but its record could not be read: nothing confirms that it was saved."}
```

Gardez l’enregistrement dans `@article`, comme le fait le scaffold.

## Connecter un agent IA

Claude Code, Cursor, Copilot dans VS Code et d’autres agents appellent des
outils par le Model Context Protocol (MCP). Une application qui a des routes
`agent:` y répond à `/mcp`, dans le même binaire, avec les
[outils](#what-a-program-can-call) que ces routes ouvrent. Il faut à l’agent
l’adresse et un jeton&nbsp;:

```console terminal — n’importe quel répertoire
$ export BLOG_TOKEN=ctat_...
$ claude mcp add --transport http blog http://127.0.0.1:3000/mcp \
    --header "Authorization: Bearer $BLOG_TOKEN"
$ claude mcp list
Checking MCP server health…

blog: http://127.0.0.1:3000/mcp (HTTP) - √ Connected
```

Demandez ensuite avec vos mots, par exemple «&nbsp;écris un article sur nos
nouveaux bureaux&nbsp;», et Claude Code appelle `articles_create`. Le shell met
le jeton lui-même dans cette commande, et Claude Code le garde dans ses
réglages, dans votre répertoire personnel. Les autres clients ci-dessous le
lisent dans l’environnement.

### Autres clients

Cursor lit `~/.cursor/mcp.json`, ou `.cursor/mcp.json` dans un projet&nbsp;:

```json ~/.cursor/mcp.json
{
  "mcpServers": {
    "blog": {
      "url": "http://127.0.0.1:3000/mcp",
      "headers": { "Authorization": "Bearer ${env:BLOG_TOKEN}" }
    }
  }
}
```

Copilot dans VS Code lit `~/.copilot/mcp-config.json`, ou `.mcp.json` à la
racine d’un espace de travail. `.vscode/mcp.json` a un autre format et concerne
un type de session plus ancien.

```json ~/.copilot/mcp-config.json
{
  "mcpServers": {
    "blog": {
      "type": "http",
      "url": "http://127.0.0.1:3000/mcp",
      "headers": { "Authorization": "Bearer ${BLOG_TOKEN}" },
      "tools": ["*"]
    }
  }
}
```

Les deux éditeurs ne voient la variable que si elle était définie avant leur
démarrage. Ne committez jamais le jeton lui-même.

Un programme à vous peut utiliser un SDK officiel. Voici celui de TypeScript,
`npm install @modelcontextprotocol/client@2.6.0`&nbsp;:

```js agent.mjs
import { Client, StreamableHTTPClientTransport } from "@modelcontextprotocol/client";

const headers = { Authorization: `Bearer ${process.env.BLOG_TOKEN}` };
const url = new URL("http://127.0.0.1:3000/mcp");
const client = new Client({ name: "reporter", version: "1.0.0" }, { versionNegotiation: { mode: "auto" } });
await client.connect(new StreamableHTTPClientTransport(url, { requestInit: { headers } }));

const made = await client.callTool({
  name: "articles_create",
  arguments: { title: "From an agent", body: "Written over MCP." },
});
console.log(made.isError, made.structuredContent);
await client.close();
```

Les tests du paquet appellent une application avec ce SDK, et la connexion
de Claude Code a été essayée à la main. Les formats de Cursor et de VS Code
viennent de leur documentation de décembre 2026.

### Ce que voit l’agent

<!-- list: points -->
- Les arguments sont côte à côte, sans le niveau qu’a un formulaire&nbsp;:
  `{"id": 1, "title": "..."}`.
- Une réponse en JSON arrive à la fois en champs et en texte, une liste sous son
  nom&nbsp;: `{"articles": [...]}`. Une page sans JSON arrive en HTML, coupée
  après 40&nbsp;000 caractères&nbsp;; mieux vaut donc [répondre aux lectures en
  JSON](#answer-reads-with-json).
- Ce qui est un 403, un 404 ou un 422 pour les autres programmes est ici un
  résultat marqué comme erreur, avec un texte qui dit à l’agent quoi faire.
- Chaque outil dit s’il ne fait que lire et s’il détruit quelque chose. Une mise
  à jour compte comme destructrice, car l’ancienne valeur est perdue. Beaucoup
  de clients demandent confirmation avant un tel appel.
- La liste contient tous les outils, même ceux dont le `before_action` refuse le
  propriétaire du jeton.

```text
The call was refused. Correct this and call again:
title: can't be blank
body: is too short (minimum is 10 characters)
```

L’adresse n’accepte que `POST`. Elle parle les versions 2026-07-28, 2025-11-25
et 2025-06-18 du protocole, avec une réponse JSON à chaque requête et sans flux
d’événements.

### Les clients qui ne peuvent pas se connecter

<!-- list: points -->
- **ChatGPT** se connecte par OAuth ou sans authentification, et n’accepte pas
  de jeton fixe.
- **claude.ai, Claude Desktop et les applications mobiles** ajoutent un serveur
  par OAuth. Un en-tête fixe existe en bêta pour certaines organisations, mais
  c’est un seul jeton pour tous les membres&nbsp;: le journal nommerait le même
  utilisateur pour tout le monde.
- **Une page web** envoie un `Origin`. Il n’est accepté que si le contrôle de
  l’hôte est actif (en développement, et partout où
  [`CYBERTRAIN_HOSTS`](requests.md#content-security-policy-force_ssl-and-hosts)
  est définie), et seulement pour un hôte de cette variable ou pour `localhost`,
  `127.0.0.1` et `[::1]`&nbsp;; sinon la réponse est un 403. Il n’y a pas non plus d’en-têtes CORS&nbsp;: la page doit donc venir de
  l’application elle-même. Cette variable active le contrôle de l’hôte pour toute
  l’application&nbsp;: indiquez chaque nom par lequel on y accède. Les agents
  hors d’un navigateur n’envoient pas d’`Origin` et n’ont besoin de rien de tout
  cela.

## Les jetons

Un jeton est `ctat_` suivi de 32 caractères. La base garde son empreinte
SHA-256, donc un jeton perdu ne peut pas être affiché de nouveau&nbsp;:
révoquez-le et émettez-en un autre. Donnez à chaque programme son propre
jeton, et il pourra être révoqué seul.

```shell terminal — hôte de production
./blog agent_token:issue ann@example.com "nightly report" 30   # 90 jours sans nombre ; le jeton est la dernière ligne
./blog agent_token:list ann@example.com
./blog agent_token:revoke 1
```

`list` affiche une ligne par jeton, avec l’id que prend `revoke`&nbsp;:

```text
1 ctat_jTJ3... expires 2027-03-25, last used never: laptop
```

Un utilisateur fait de même sur `/account/agent_tokens`, où un jeton vaut 30,
90 ou 365 jours et où l’émission demande le mot de passe actuel. Les tâches
n’en demandent pas&nbsp;: qui peut les lancer a déjà la base.

### Quand un jeton cesse de fonctionner

<!-- list: points -->
- Ses jours sont écoulés, ou il a été révoqué.
- Le mot de passe de l’utilisateur a changé&nbsp;: sur la page de compte, par
  une réinitialisation, avec `./blog user EMAIL`, ou par tout autre `save`
  d’un nouveau mot de passe. Tous les jetons de l’utilisateur disparaissent.
  Seuls `update_columns` et `update_all`, qui sautent les callbacks, les
  laissent.
- L’utilisateur a été supprimé.
- Avec `--confirmable`, l’utilisateur n’a pas confirmé l’adresse.

Un verrouillage ne met fin à aucun jeton, comme il ne met fin à aucune session
ouverte&nbsp;: il ne refuse que les nouvelles connexions.

Une requête avec un jeton `ctat_` non valide donne un 401. Elle ne retombe
jamais sur la session du navigateur ni sur un visiteur. Un jeton Bearer d’une
autre sorte va à l’application comme avant, donc
`authenticate_with_http_token` continue de fonctionner ([Authentification HTTP
par jeton](requests.md#parameterised-headers)).

## Le journal des appels

Chaque appel d’une action avec un jeton valide laisse une ligne dans
`agent_events`, qu’il ait réussi ou été refusé&nbsp;:

| Colonne | Contenu |
| --- | --- |
| `agent_token_id`, `token_name`, `user_id` | de qui était l’appel |
| `tool_name`, `tool_route`, `record_key` | `articles_update`, `PATCH /articles/:id` et l’id de l’enregistrement |
| `argument_names` | les noms envoyés, comme `id title`&nbsp;; jamais les valeurs |
| `result`, `status` | `success`, `unconfirmed`, `invalid`, `refused`, `limited`, `redirected` ou `error`, et le statut HTTP |
| `request_id`, `ip_address` | pour retrouver la requête dans le [journal du serveur](logs-and-errors.md#request-ids) |
| `created_at`, `finished_at` | quand il a commencé et fini |

`AgentEvent` est un modèle ordinaire&nbsp;: `AgentEvent.where(user_id:
user.id).order(id: :desc)` liste ce que des programmes ont fait pour un
utilisateur.

Une écriture reçoit sa ligne avant que l’action s’exécute. Si la ligne ne peut
pas être écrite, l’écriture est refusée par un 503. Une ligne survit à son
jeton et à son utilisateur. Les requêtes avec un jeton non valide, celles qui
dépassent la limite du jeton, celles pour `/openapi.json` et la demande de la
liste des outils par un agent ne laissent pas de ligne.

La table grandit à chaque appel&nbsp;; élaguez-la donc de temps en
temps&nbsp;:

```console terminal — hôte de production
$ ./blog agent_token:prune 180
deleted 0 agent events older than 180 days
```

## Le document OpenAPI

`GET /openapi.json` décrit les outils en OpenAPI 3.1&nbsp;: chaque chemin, ses
arguments avec leurs types et les limites de vos validations, et les réponses.
Les générateurs de clients le lisent, les agents aussi.

```console terminal — n’importe quel répertoire
$ curl -s http://127.0.0.1:3000/openapi.json -H "Authorization: Bearer $TOKEN"
```

Le corps de `articles_create` dans ce document, pour un titre d’au plus 100
caractères&nbsp;:

```json
{
  "type": "object",
  "properties": {
    "article": {
      "type": "object",
      "properties": {
        "title": { "type": "string", "minLength": 1, "maxLength": 100 },
        "body": { "type": "string", "minLength": 10 }
      },
      "required": ["title", "body"],
      "additionalProperties": false
    }
  },
  "required": ["article"],
  "additionalProperties": false
}
```

Les règles que JSON Schema ne sait pas dire (`uniqueness`, un `format:` avec
une Regexp, une règle avec un `if:`) sont écrites en clair dans la
`description`. Quand un modèle a un callback `before_validation`, qui peut
compléter ce qui manque, aucun argument n’est `required`.

Le document exige un jeton valide, car il liste aussi les routes d’une zone
d’administration. Sans jeton, une route ou un fichier à vous à ce chemin
répond comme avant&nbsp;; s’il n’y en a pas, la réponse est 401. Il montre
tous les outils à tous les jetons, même ceux dont le `before_action`
refuserait le propriétaire.

## Réglages

| Variable | Attribut | Par défaut |
| --- | --- | --- |
| `CYBERTRAIN_AGENT_RATE_LIMIT` | `agent_rate_limit` | `60` requêtes par minute et par jeton |
| `CYBERTRAIN_AGENT_FAILURE_LIMIT` | `agent_failure_limit` | `20` requêtes par minute avec un jeton non valide par adresse cliente. Au-delà, un jeton valide venant de cette adresse attend aussi |
| `CYBERTRAIN_OPENAPI_PATH` | `openapi_path` | `"/openapi.json"`&nbsp;; une valeur vide désactive le document |
| `CYBERTRAIN_AGENT_PATH` | `agent_path` | `"/mcp"`&nbsp;; une valeur vide désactive le serveur MCP. Une route à vous à ce chemin arrête le démarrage |

`0` désactive une limite. Le `rate_limit` d’un contrôleur compte aussi, pour
les programmes comme pour les navigateurs. Derrière un proxy, réglez les
[proxys de confiance](requests.md#rate-limiting-and-the-client-address), sinon
tous les clients comptent pour une seule adresse.

Pour tout ce qu’ouvre `agent:`, un jeton vaut le mot de passe de son
utilisateur&nbsp;: servez donc l’application en https.

### Ce que cela ne fait pas

<!-- list: points -->
- Il n’y a pas de jeton en lecture seule. Un jeton peut ce que peut son
  propriétaire, dans les limites des outils.
- Vos propres actions, comme `POST /articles/1/publish`, ne peuvent pas être
  ouvertes. Un `update` de colonne peut les remplacer.
- Il n’y a ni opérations en masse ni envoi de fichiers.
- Une action qui diffuse sa réponse en flux donne un 406.
- Il n’y a pas d’OAuth&nbsp;: un service qui ne se connecte que par OAuth ne
  peut pas utiliser ces jetons ([Les clients qui ne peuvent pas se
  connecter](#clients-that-cannot-connect)).
- Le serveur MCP n’a que des outils&nbsp;: ni ressources, ni prompts, ni
  notifications.
- Les lectures vont à la base principale, même avec des
  [réplicas](models.md#read-replicas).

## Dépannage

| Vous voyez | Regardez |
| --- | --- |
| `config/routes.rb: agent: needs access tokens; run cybertrain generate agent_tokens` | Le générateur n’a pas été lancé, ou `app/models/agent_token.rb` ou `agent_event.rb` a disparu |
| `config/routes.rb: agent: needs require "cybertrain/generator/agent" in bin/gen.rb, ...` | Le paquet ou sa ligne manque ([Ce que gen refuse](#what-gen-refuses)) |
| 401 `The access token is not valid` | Le jeton a expiré, a été révoqué ou est parti avec un ancien mot de passe&nbsp;: `./blog agent_token:list EMAIL`. Certains proxys suppriment l’en-tête `Authorization` |
| Un 401 `An access token is required` sur `/mcp` | Le client n’a pas envoyé d’en-tête `Authorization`. Si sa configuration nomme une variable, elle n’était pas définie là où le client a démarré |
| Un 403 `This Origin may not use the MCP server` | Le client s’exécute dans une page web dont l’hôte n’est pas dans `CYBERTRAIN_HOSTS` |
| `agent_path ("/mcp") is the path of the route ...` au démarrage | L’application a une route à ce chemin&nbsp;: déplacez le serveur MCP avec `CYBERTRAIN_AGENT_PATH` |
| Un 303 vers `/session/new`, ou un 403 `Invalid authenticity token` sur une écriture | Aucun en-tête `Authorization` n’est arrivé, la requête était donc celle d’un navigateur |
| 403 `This action is not open to access tokens` | Il manque à `resume_session` la ligne `return resume_agent if agent_request?`&nbsp;: relancez `cybertrain generate agent_tokens` |
| 403 `Not allowed` | Un `before_action` a redirigé le propriétaire du jeton. Posez-y `flash[:alert]` pour dire pourquoi |
| 404 pour une action qui existe | L’action n’est pas dans `agent:`&nbsp;; `destroy` doit être nommé |
| 415 sur une écriture | Il manque à la requête `Content-Type: application/json` |
| 422 `The record was not saved` | L’action a répondu par un succès, mais son enregistrement montre que rien n’a été écrit |
| 422 `The record is still there` | `destroy` a répondu par un succès, mais la ligne est toujours dans la table&nbsp;: la suppression a été refusée, ou marquée avec `update_columns` |
| 200, et rien n’a changé | L’action a refusé par une redirection à elle ([Refuser dans un before_action](#refuse-in-a-before_action)) |
