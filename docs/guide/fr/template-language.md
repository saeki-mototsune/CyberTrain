---
description: "Ce que peut contenir une vue CyberTrain : les balises ERB de Rails et la grammaire de Ruby, interprétées à l’exécution, et ce qu’un template peut appeler."
source_sha256: 8e8e96cdaa499d3fb2ae55a8f0562c2f4f9e48ab2e686ea9d22b9e1f7ba06b8d
---
# Référence du langage de templates de Cybertrain

Les vues de Cybertrain (`app/views/**/*.html.erb`) s’écrivent comme celles de Rails&nbsp;: les balises, presque toute la grammaire de Ruby, et des partiels, des variables locales et des Hash qui se comportent comme dans Rails 8.1. Ce n’est pas du Ruby compilé, elles sont interprétées&nbsp;: ce qu’un template peut appeler est donc une liste. Cette page est cette liste, et dit aussi ce qui manque.

## Ce qui est du Ruby ici, et ce qui n’en est pas

Spinel, le compilateur, n’a pas d’`eval`&nbsp;: un template est donc analysé, puis exécuté par un interpréteur (D9 dans `docs/design.md`), en développement comme en production. Sa grammaire est celle de Ruby, ses méthodes ne le sont pas&nbsp;: chaque type en a une table fixe ([Table des méthodes par type](#per-type-method-table)), et il n’y a ni `send` ni `method_missing`. Une méthode absente de la table est une erreur qui la nomme&nbsp;; rien n’est ignoré en silence.

### Ce qu’un template ne peut pas dire

Chacune de ces constructions est une `SyntaxError` qui donne la ligne, trouvée par [`cybertrain check`](check.md) et au démarrage du binaire&nbsp;:

| Pas dans un template | À écrire à la place |
| --- | --- |
| les constantes&nbsp;: `Time.now`, `Post::STATES`, `when String` | une valeur venant du contrôleur, ou un [helper](#application-helpers) |
| `begin ... rescue ... end`, `ensure` | `value rescue other` ([`rescue`](#rescue)), ou un helper |
| `def`, `class`, `module`, `return`, `self` | un helper&nbsp;; `next if x` quitte un bloc |
| les heredocs | une String sur plusieurs lignes |
| `$1`, `$~` et les autres variables globales | `m = text.match(/(\d+)/)`, puis `m[1]` |
| les paramètres nommés et le paramètre `&block` d’un bloc ou d’une lambda | des paramètres positionnels |
| `record.title = "x"` | une variable locale, ou le contrôleur |
| les motifs `case ... in`, `3r`, `2i` | `when`, un Float |
| `defined?(post.title)`, `defined?(yield)` | `defined?(title)`, `defined?(@title)`&nbsp;: le nom d’une variable seulement |

Trois autres différences apparaissent à l’exécution du template&nbsp;:

- **Une String n’est pas partagée.** Après `b = a; a << "x"`, `b` garde l’ancien texte, alors que Ruby change les deux. `<<` sur une String demande une variable locale ou une variable d’instance à sa gauche. Les Array et les Hash sont partagés, comme en Ruby.
- **`rescue` n’attrape pas une méthode que l’interpréteur n’a pas** ([`rescue`](#rescue)).
- **Au plus 24 niveaux** de blocs et de lambdas autour de l’appel d’une lambda&nbsp;: une lambda qui s’appelle elle-même ne va donc pas plus loin.

<details><summary>Où cela se trouve dans le source — les fichiers du pipeline de templates</summary>

Le pipeline se trouve dans `cybertrain/template/`&nbsp;:

| Fichier | Rôle |
| --- | --- |
| `lexer.rb` | Sépare le source en balises `<% %>`/`<%= %>`/`<%== %>`/`<%# %>` et en texte, et rogne les espaces comme Rails |
| `parser.rb`, `expr_parser.rb`, `expr_lexer.rb`, `expr_literals.rb`, `statements.rb`, `control_flow.rb` | Lisent toutes les balises d’un template comme un seul programme Ruby, et en font un AST |
| `local_names.rb` | Les variables locales que le parseur a vu affecter |
| `ast.rb` | Les classes de nœuds de l’AST que produit le parseur |
| `inode.rb` | `Compile` aplatit l’AST en `INode` monomorphes (un «&nbsp;kind&nbsp;» entier plus des emplacements typés) pour une interprétation rapide |
| `interpreter.rb` | Parcourt les `INode`&nbsp;; détient, pour chaque type, la table de «&nbsp;quelles méthodes existent&nbsp;» |
| `rare_values.rb`, `control.rb`, `closures.rb`, `pattern_methods.rb`, `value_methods.rb` | Les opérateurs plus rares de l’interpréteur, ses instructions, ses lambdas, les méthodes des intervalles et des expressions régulières, et celles de toute valeur et de `nil`, `true` et `false` |
| `helpers.rb`, `link_helpers.rb`, `asset_helpers.rb`, `text_helpers.rb`, `form_helpers.rb`, `form_tags.rb`, `render_helpers.rb` | `link_to`, `form_with`, `render`, `pluralize`, ... — tout ce qu’un template appelle sans receveur |
| `form_builder.rb` | Le `f` passé par `form_with(...) do \|f\| ... end` |
| `engine.rb` | Charge les sources `.html.erb` — depuis le disque sous une racine, ou depuis la table intégrée `gen/views.rb` (`Engine.embedded`) —, les analyse (et éventuellement les met en cache), et les rend avec un layout |
| `limits.rb` | `MAX_RENDER_DEPTH`, la limite par défaut d’imbrication des rendus |
| `helper_object.rb` | `HelperObject`, la base de l’objet helper d’un sous-système (le constructeur `turbo_stream`) |
| `turbo_stream_builder.rb`, `stream_helpers.rb` | Dans le paquet cybertrain-hotwire, chargés par `cybertrain/streams`&nbsp;: le constructeur `turbo_stream`, et `turbo_stream_from`, `signed_stream_name`, `stream_source_path` |

</details>

## Balises

| Balise | Signification |
| --- | --- |
| `<% code %>` | Exécute des instructions&nbsp;; n’affiche rien par elle-même |
| `<%= expr %>` | Affiche la valeur, échappée pour le HTML |
| `<%== expr %>` | Affiche la valeur **sans** échappement |
| `<%# comment %>` | Ignoré, sauf le [commentaire `locals:`](#the-strict-locals-comment) |

Les espaces et les fins de ligne sont ceux de Rails&nbsp;:

- Une balise `<% %>` ou `<%# %>` seule sur sa ligne emporte toute la ligne&nbsp;: les structures de contrôle ne laissent donc pas de lignes vides dans le HTML.
- `<%= x -%>` supprime la fin de ligne qui la suit. Sur les autres balises, `-%>` et `<%-` ne changent rien.
- `<%%` dans le texte est un `<%` littéral, jusqu’au prochain `%>`&nbsp;; `%%>` dans une balise est un `%>` littéral qui ne la ferme pas, ce que Rails n’a pas.
- Un commentaire peut terminer une balise (`<% x = 1 # note %>`).

Une balise contient autant d’instructions que vous voulez, sur des lignes ou séparées par `;`, et une instruction peut commencer dans une balise et finir dans une autre, plus loin.

### Le commentaire de locals stricts

Un commentaire qui commence par `locals:` déclare les variables locales que prend un template, presque toujours un partiel&nbsp;:

```erb
<%# locals: (post:, size: 1, label: "No. #{size}", **options) %>
<%= tag.h2 post.title, **options %>
```

- Un nom sans valeur par défaut est obligatoire, une valeur par défaut peut utiliser les noms qui la précèdent, et `**options` prend le reste sous forme de Hash à clés Symbol. `<%# locals: () %>` signifie que le partiel n’en prend aucune.
- Une variable locale manquante ou inconnue est une erreur&nbsp;: `"missing local 'post' for posts/_form.html.erb"`, `"unknown local 'extra' for posts/_form.html.erb"`.
- Comme dans Rails, le commentaire peut se trouver n’importe où dans le fichier, sur une seule ligne, avec une espace après `<%#`. `<%#locals: ... %>` et un commentaire sur plusieurs lignes sont de simples commentaires.
- Sans lui, un partiel prend tout ce qu’on lui passe&nbsp;; `local_assigns` en est le Hash (`local_assigns[:size]`, `local_assigns.key?(:size)`, `local_assigns.fetch(:size, 1)`).

## Expressions

### Littéraux

Les nombres, String, Symbol, Array, Hash, intervalles et expressions régulières s’écrivent comme en Ruby&nbsp;: `1_000`, `0xff`, `1e3`, `"a #{b}"`, `%w[a b]`, `%i[a b]`, `:"a b"`, `[*list, 4]`, `{ id:, "data-x" => 1, **rest }`, `1..5`, `/ab+/i`.

Un Hash a les clés qui sont écrites, comme en Ruby. `{ size: 1 }` a le Symbol `:size`, `{ "size" => 1 }` a le texte, et l’un ne trouve pas l’autre&nbsp;:

```erb
<% h = { size: 1 } %>
<%= h[:size] %>         <%# 1 %>
<%= h["size"] %>        <%# nothing: there is no such key %>
<%= counts[post.id] %>  <%# the key 7 of Comment.group(:post_id).count %>
```

`params` et `flash` se lisent aussi bien par Symbol que par texte.

### Variables

- **`@title` et `title` sont deux variables.** `@title` est la variable d’instance que l’action a définie, et vaut `nil` si rien ne l’a fait. `title` est une variable locale, ou un appel du helper `title`.
- Un nom nu qui n’est ni l’un ni l’autre est une erreur, avec une indication quand une variable d’instance porte ce nom&nbsp;: `"undefined helper 'title' (did you mean @title?)"`.
- Les variables locales viennent des affectations, des paramètres de bloc, de `render "form", post: @post` et du `render locals:` d’un contrôleur. [Ce que voit un partiel](#what-a-partial-sees) dit quel template voit quoi.

### Appels de méthode

```erb
post.title
post.comments.first(3)
post.author&.name               <%# nil when there is no author %>
link_to "Show", post_path(post), class: "button"
link_to("Show", post, **options)
names.map(&:upcase)
```

Les espaces et les parenthèses se lisent comme en Ruby, ce qui se voit à deux endroits. `items.size -1` appelle `size` avec `-1` et est une erreur&nbsp;: écrivez `items.size - 1`. Et `show (1), 2` ou `list [0]` ont le même sens qu’en Ruby, selon que le nom est ou non une variable locale.

Un helper prend ses options en mots-clés, en `**options` ou, là où Rails a un argument d’options, en Hash entre accolades&nbsp;: `link_to "Show", post, { class: "button" }`. À côté de mots-clés, un Hash entre accolades est un argument à part, comme en Ruby&nbsp;: `link_to "All", { action: :index }, class: "button"`.

Un Hash dont les clés sont du texte, comme ce que le client a envoyé, ne peut pas définir une option qui change ce que fait un helper&nbsp;: `render(**hash)` avec la clé `"partial"` est une erreur, et `"host"` dans un helper de chemin est un paramètre de requête.

### Opérateurs

Tous ceux de Ruby, avec la priorité de Ruby&nbsp;: l’arithmétique et `**`, `==` `!=` `<=>` `===` `<` `>` `<=` `>=`, `=~` `!~`, `&&` `||` `!`, `and` `or` `not`, `? :`, `..` `...`, `&.`, `<<`, `& | ^ ~`, `defined?` (du nom d’une variable seulement).

- L’arithmétique prend des Integer et des Float. `+` joint aussi des String et des Array, `-`, `&` et `|` prennent des Array, `*` répète une String ou un Array, et `"%d of %d" % [1, 2]` met en forme.
- Un Integer à une puissance négative est une erreur, car il n’y a pas de rationnels&nbsp;; un Integer divisé par 0 donne l’erreur `"divided by 0"`.
- `==` entre deux enregistrements sauvegardés compare le modèle et l’`id`. Une `SafeString` est égale à une String de même texte.

## Instructions

### Conditions et `case`

```erb
<% if @posts.empty? %>None<% elsif @posts.size > 9 %>Many<% else %>Some<% end %>
<%= link_to "Edit", edit_post_path(@post) if admin? %>

<% case @post.status %>
<% when "draft", "review" %>unpublished
<% when /\Apub/ %>live
<% else %>?
<% end %>
```

`if`, `unless` et `case` sont aussi des valeurs&nbsp;: `<% css = if @on then "on" else "off" end %>`. `when` compare comme le `===` de Ruby avec une valeur, un intervalle ou une expression régulière&nbsp;; une classe est une constante, qu’un template ne peut pas nommer. Un `case` sans sujet prend des conditions.

### Boucles

```erb
<% @posts.each_with_index do |post, i| %>
  <% next if post.hidden? %>
  <%= i + 1 %>. <%= post.title %>
  <% break if i == 9 %>
<% end %>
```

`each` et ses semblables, `3.times`, `1.upto(5)`, `for x in list`, `while`, `until` et `loop do` affichent leur corps à chaque tour, avec `next` et `break`, qui peuvent porter une valeur. `next` et `break` sont des instructions à part entière&nbsp;: écrivez `<% next if x %>`, pas `y = x || next`.

Une boucle sur un intervalle d’entiers n’en garde pas la liste&nbsp;: sa longueur ne coûte rien, et `(1..).each` tourne jusqu’à son `break`. `map`, `select` et `to_a` construisent la liste.

### Blocs

Un bloc est `{ |x| ... }` ou `do |x| ... end`, dans une balise ou sur plusieurs, avec les paramètres positionnels de Ruby&nbsp;: `|a, b = 1, *rest|`, `|(key, value), i|`, `it`, `_1`. `&:name`, `&method(:helper)` et `&block` en transmettent un.

| Appelé sur | Méthodes qui prennent un bloc |
| --- | --- |
| Array, intervalle | `each` `each_with_index` `each_with_object` `each_slice` `each_cons` `reverse_each` `map`/`collect` `select`/`filter` `reject` `find`/`detect` `any?` `all?` `none?` `count` `sum` `sort_by` `min_by` `max_by` `group_by` `index_by` `to_h` |
| Hash | les mêmes, sur ses paires&nbsp;; `each_pair` `each_key` `each_value`&nbsp;; `fetch(key) { }` |
| Integer | `times` `upto` `downto` `step` |
| String | `sub` `gsub` |
| un helper | `form_with`, `content_for`, `content_tag`, `tag.div` et d’autres, et [les vôtres](#application-helpers) |

- `with_index` suit `each`, `map` et les autres&nbsp;: `<% posts.each.with_index(1) do |post, n| %>`.
- `select` et `reject` d’un Hash renvoient un Hash. `group_by` a pour clés les valeurs du bloc, un Symbol ou un nombre restant tel quel.
- `sum` additionne des nombres&nbsp;; pour des String, utilisez `join`.
- `inject`, `reduce`, `flat_map`, `filter_map`, `partition` et `sort { }` n’existent pas. Utilisez `each_with_object`, `sum`, `map` et `sort_by`, ou calculez la valeur dans un helper.
- Une variable affectée pour la première fois dans un bloc disparaît avec lui&nbsp;; une variable du dehors est la même variable au-dedans, comme en Ruby.

### Lambdas

```erb
<% row = ->(name, value = "-") do %>
  <tr><th><%= name %></th><td><%= value %></td></tr>
<% end %>
<% row.call("Author", @post.author) %>
<% row.("Views") %>
```

`lambda { }`, `proc { }` et `->(x) { }` voient les variables qui les entourent. Appelez-en une avec `.call`, `.()` ou `[]`, ou passez-la comme `&row`.

### Affectation

```erb
<% total = 0 %>
<% @posts.each { |post| total += post.views } %>
<% first, *rest = @posts.to_a %>
<% @title ||= "Posts" %>
<% options[:class] = "wide" %>
```

Les variables locales, les variables d’instance et les éléments d’un Array ou d’un Hash acceptent `=` et tous les `op=`&nbsp;; `a, (b, *c) = list` décompose une liste. Une affectation est aussi une valeur&nbsp;: `<% if (user = @post.author) %>`.

### `rescue`

`<%= @post.author.name rescue "unknown" %>` attrape ce qui échoue avec une valeur&nbsp;: une méthode appelée sur `nil`, la comparaison d’une String et d’un nombre, une division par zéro, une erreur que lève un helper.

Il n’attrape pas une méthode, ou un helper appelé avec des arguments, qui n’existe pas ici (`title.titleise rescue "-"`)&nbsp;: cela cacherait un manque ou une faute de frappe derrière la valeur de repli. L’erreur est `Cybertrain::Template::UnknownCall`.

## Table des méthodes par type

Ces méthodes peuvent être appelées sur une valeur, en plus des [opérateurs](#operators) et des méthodes de la section [Blocs](#blocks). `nil?`, `present?`, `blank?`, `presence` et `in?(list)` existent sur toute valeur&nbsp;; un texte fait seulement d’espaces est blank, y compris ceux d’Unicode.

| Type | Méthodes | Exemple |
| --- | --- | --- |
| `String` | `upcase` `downcase` `capitalize` `strip` `size`/`length` `empty?` `to_s` `to_i` `html_safe` `html_safe?` `include?(s)` `start_with?(s, ...)` `end_with?(s, ...)` `match?(re)` `match(re)` `sub` `gsub` `scan` `split`, `s[0]`, `s[0..3]`, `s[/re/]` | `title.strip.upcase` |
| `SafeString` | `html_safe` `html_safe?` `to_s`, et les méthodes d’une String, dont le résultat n’est plus sûr | `raw('<b>').size` |
| `Integer` | `to_s` `to_i` `to_f` `zero?` `positive?` `negative?` `abs` | `post.comments.size.zero?` |
| `Float` | `to_s` `to_i` `to_f` `zero?` `positive?` `negative?` `abs` `round` `round(n)` `floor` `ceil` | `price.round(2)` |
| `Time` | `year` `month` `day` `hour` `min` `sec` `strftime(fmt)` `to_s` `to_i` | `post.created_at.strftime('%Y-%m-%d')` |
| `Array` | `size`/`length`/`count` `empty?` `any?` `none?` `first` `first(n)` `last` `last(n)` `take(n)` `drop(n)` `reverse` `include?(x)` `join(sep)` `to_a` `to_h` `tally` `sum` `min` `max` `sort` `uniq` `compact` `flatten` `zip(other)` `to_s`, `a[0]`, `a[1..]`, `a[0, 2]` | `post.comments.any?` |
| `Hash` | `h[key]` `fetch(k)` `fetch(k, default)` `dig(k, ...)` `key?(k)` `size`/`length`/`count` `empty?` `any?` `none?` `keys` `values` `compact` `to_a` `to_s` | `options.fetch(:size, 1)` |
| `Range` | `begin` `end` `first(n)` `last(n)` `include?(x)` `cover?(x)` `step(n)` `to_a`, et les méthodes d’un Array | `(1..5).to_a.join(" ")` |
| `Regexp`, `MatchData` | `match?(s)` `match(s)` `source`&nbsp;; `m[1]` `m[:name]` `captures` `named_captures` `pre_match` `post_match` `to_a` | `title.match(/(\d+)/)` |
| une lambda ou une proc | `call(...)` `.(...)` `[...]` | `row.call(1)` |
| `Errors` | `any?` `empty?` `count`/`size` `full_messages` `full_messages_for(a)` `messages` `details` `attribute_names` `key?(a)`/`include?(a)` `added?(a, type)` `of_kind?(a, type)` `objects` `first`, plus `errors[:attr]` et les méthodes à bloc de [Blocs](#blocks) | `post.errors.full_messages.join(', ')` |
| `Error` (une de `errors`) | `attribute` `type` `message` `full_message` `options` `details` | `error.full_message` |
| `Params` | `key?(k)`/`has_key?(k)`/`include?(k)` `fetch(k)` `fetch(k, default)` `dig(k, ...)` `empty?`, plus `params[key]` | `params[:id]` |
| `Page` (`Relation#page`) | `number` `per` `row_offset` `next?` `prev?` `next_number` `prev_number` | `@page.next?` |
| `Symbol` | `to_s` | `:draft.to_s` |
| `true`, `false` | `to_s` `inspect` `try` | `admin?.to_s` |
| `nil` | `to_s` `to_a` `to_h` `to_i` `to_f` `inspect`, et `try`, qui répond `nil` | `@posts.to_a.size` |

Une méthode absente de la table est une `RuntimeError` (`"undefined method 'first' for Time"`), tout comme des arguments que ne prend pas une méthode qui y figure.

Affichés avec `<%= %>`, un Array et un Hash apparaissent comme le montre `inspect`, guillemets échappés (`{size: 1, "a" => nil}`, comme l’écrit Ruby 3.4)&nbsp;; un enregistrement s’affiche `#<Post id: 7>`, dans un Array ou un Hash aussi, jamais avec ses attributs&nbsp;; toute autre valeur affiche son `to_s`.

## Les modèles dans les templates

Une sous-classe de `Cybertrain::Model` (un `Post`, un `Note` générés, ...) résout un nom nu dans cet ordre (`Interpreter#model_method`)&nbsp;:

1. Sept méthodes intégrées, toujours disponibles&nbsp;: `id`, `persisted?`, `new_record?`, `destroyed?`, `marked_for_destruction?`, `to_param` (`id.to_s`), `errors` (un `Errors`, [Table des méthodes par type](#per-type-method-table)).
2. `read_attribute(:name)` — une colonne générée.
3. `read_association(:name)` — un `has_many`, un `has_one` ou un `belongs_to` généré.
4. `call_view_method(:name)` — un `def` sans argument écrit à la main que le générateur de modèles a trouvé dans `app/models/**/*.rb` (jamais d’arité).

```erb
<%= post.title %>            <%# read_attribute %>
<% post.comments.each do |c| %>...<% end %>   <%# read_association %>
<%= post.summary %>          <%# call_view_method %>
<%= post.errors.full_messages.join(", ") %>
```

Si les trois recherches (2 à 4) répondent toutes `nil`, `attribute_or_method?(:name)` décide s’il s’agissait d’un nom légitime qui contient simplement `nil` (renvoie le `nil`) ou d’une faute de frappe (`"undefined method 'bogus' for Post"`).

**Les modèles générés y répondent d’après leur schéma.** `spin run gen` émet `attribute_or_method?` dans chaque modèle sous la forme d’un `case` sur ses colonnes (une colonne renommée sous ses deux noms), ses associations et ses méthodes de vue publiques&nbsp;: `<%= post.titel %>` sur un modèle généré donne donc `"posts/show:3: undefined method 'titel' for Post"`, tandis qu’une colonne qui contient `nil` s’affiche vide. Le `Cybertrain::Model#attribute_or_method?` *de base* (dans `model.rb`) renvoie toujours `true`&nbsp;: une sous-classe de `Cybertrain::Model` écrite à la main qui ne le redéfinit pas affiche un nom inconnu comme vide.

Deux modèles sauvegardés se comparent avec `==` par nom de modèle et par `id` (`Model#==`)&nbsp;; un enregistrement non sauvegardé (id 0) n’est égal à rien, lui-même compris. L’opérateur est accessible via l’opérateur `==` ordinaire (dispatch natif de l’égalité, pas `call_method`).

## Helpers et constructeur de formulaires

Chaque appel sans receveur va à `Helpers#helper_call` (`helpers.rb`), qui essaie, dans l’ordre&nbsp;: les méthodes intégrées ci-dessous&nbsp;; les helpers d’un sous-système chargé (`turbo_stream_from`, `turbo_stream`, `signed_stream_name` et `stream_source_path` existent avec `require "cybertrain/streams"`, du paquet [cybertrain-hotwire](realtime.md#adding-the-package))&nbsp;; dans le template d’un [composant](#components), les méthodes de vue de ce composant (pour un appel sans bloc)&nbsp;; dans une requête, les méthodes `helper_method` du contrôleur ([Concerns et `helper_method`](requests.md#concerns-and-helper_method))&nbsp;; un nom finissant par `_path`/`_url` comme un helper de route généré (via `Cybertrain::Views.url_resolver`, qui lève `"no routes"` tant que l’application n’en a pas installé un)&nbsp;; les [helpers de l’application](#application-helpers)&nbsp;; sinon il lève `"undefined helper 'name'"`.

| Helper | Signature | Remarques / exemple |
| --- | --- | --- |
| `link_to` | `link_to(text, address, **attributes)`, `link_to(address, **attributes) do ... end` | `text` est échappé sauf si c’est une `SafeString`&nbsp;; toute autre option est un attribut (`target:`, `rel:`)&nbsp;; `method:` écrit `data-method`, qui ne fait rien sans un JavaScript qui le lit ([Liens et boutons](#links-and-buttons)) |
| `button_to` | `button_to(text, address, method:, params:, form:, form_class:, **attributes)`, `button_to(address, ...) do ... end` | un seul bouton dans un `<form class="button_to">`&nbsp;; les autres options sont les attributs du bouton ([Liens et boutons](#links-and-buttons)) |
| `form_with` | `form_with(model:, url:, scope:, method:, **options) do \|f\| ... end` | `model:` nouveau → route de collection + POST, persisté → route de membre + PATCH&nbsp;; `[parent, child]` pour une route imbriquée, `[:admin, @article]` pour une route dans un namespace&nbsp;; `url:`/`method:` les remplacent&nbsp;; `scope: :q` nomme les champs `q[term]`&nbsp;; le reste est dans [Formulaires](#forms) |
| `select_tag` | `select_tag(name, option_tags = nil, include_blank:, prompt:, multiple:)` | `select_tag "order", options_for_select([["Newest", "new"], ["Oldest", "old"]], "old")` → `<select name="order" id="order">...</select>`&nbsp;; un `option_tags` qui n’est pas une `SafeString` est échappé&nbsp;; `multiple: true` le nomme `order[]`&nbsp;; les autres mots-clés sont des attributs |
| `options_for_select` | `options_for_select(choices, selected = nil)` | les lignes `<option>` de valeurs, de paires `[text, value]` ou d’un Hash (`options_for_select("A" => 1)`)&nbsp;; `selected` est une valeur ou un Array de valeurs, comparées comme des String&nbsp;; les groupes relèvent de `grouped_options_for_select` |
| `options_from_collection_for_select` | `options_from_collection_for_select(records, :id, :name, selected = nil)` | une `<option>` par enregistrement, sa valeur et son texte lus comme les lit `f.collection_select` |
| `t`, `translate` | `t(key, scope:, default:, count:, locale:, name: value)` | le texte de `key` dans la locale de la requête, échappé&nbsp;; `t(".title")` dans `posts/index.html.erb` lit `posts.index.title`, dans le partial `posts/_form.html.erb` `posts.form.title`&nbsp;; une clé en `_html` écrit son HTML et échappe les valeurs ([Internationalisation](i18n.md#looking-up-text)). `scope: "posts"` se place devant la clé. `default:` est un texte, un Symbol (une autre clé), un Hash de formes plurielles, ou une liste de ceux-ci. Un bloc lève une erreur |
| `l`, `localize` | `l(time_or_date, format: :short, locale:, zone:)` | les `time.formats` / `date.formats` de la locale, ou un motif strftime avec les noms des jours et des mois de la locale ([Dates et heures](i18n.md#dates-and-times)) |
| `label_tag`, `text_field_tag`, `hidden_field_tag`, `submit_tag` | `label_tag(name, text = nil)`, `text_field_tag(name, value = nil)`, `hidden_field_tag(name, value = nil)`, `submit_tag(value = "Save changes")` | les balises de formulaire sans modèle&nbsp;: `label_tag(:term)` → `<label for="term">Term</label>`&nbsp;; `submit_tag` s’appelle `commit` et écrit `data-disable-with` (`data: { disable_with: false }` l’omet)&nbsp;; les autres options sont des attributs&nbsp;; les autres balises sont listées dans [Formulaires](#forms) |
| `check_box_tag` | `check_box_tag(name, value = "1", checked = false)` | une case à cocher sans modèle ni champ caché, si bien qu’une case non cochée n’envoie rien&nbsp;: `check_box_tag :remember_me` → `<input type="checkbox" name="remember_me" id="remember_me" value="1">`&nbsp;; les autres mots-clés sont des attributs |
| `render` | `render "name"` / `render "name", k: v` / `render partial: "name", locals: { k: v }` / `render partial: "comment", collection: @comments` / `render @comments` / `render component: "card", k: v` | voir [Layouts, `yield`, `content_for`, partiels](#layouts-yield-content_for-partials), [Collections](#collections) et [Composants](#components) |
| `h`, `escape` | `h(text)` | échappe&nbsp;; une `SafeString` passe sans être échappée |
| `raw` | `raw(text)` | enveloppe le texte dans une `SafeString` (affiché sans échappement) |
| `pluralize` | `pluralize(count, singular, plural = nil, plural:, locale:)` | `pluralize(1, "comment")` → `"1 comment"`&nbsp;; `pluralize(2, "mouse")` → `"2 mice"` (les inflexions anglaises par défaut de Rails, via `Cybertrain::Inflector`, dans une page en anglais seulement&nbsp;: dans une autre locale le mot reste tel quel&nbsp;; les inflexions définies par l’application ne sont pas prises en charge)&nbsp;; un troisième argument explicite l’emporte toujours |
| `truncate` | `truncate(text, length: 30, omission: "...", separator:, escape: true)` | `truncate("Hello world", length: 8)` → `"Hello..."`&nbsp;; compte des caractères&nbsp;; la réponse est du HTML échappé (`escape: false` pour ne pas échapper)&nbsp;; la sortie d’un bloc suit un texte coupé. Pour une limite en octets, le code Ruby a `String#truncate_bytes(limit)`&nbsp;: au plus `limit` octets, le "…" final d’un texte coupé compris, jamais un demi-caractère (`omission: ""` pour aucune marque) |
| `sanitize` | `sanitize(html, tags: [...], attributes: [...])` | la liste autorisée de Rails (`b`, `i`, `a`, `p`, `ul`, `img` ... avec `href`, `src`, `class`, `title` ...)&nbsp;: les autres balises sont retirées en gardant leur texte, `script`, `style`, `iframe` et semblables avec leur contenu, les commentaires aussi&nbsp;; `href`/`src` ne restent que pour `http`, `https`, `mailto`, `tel`, `ftp` ou une URL relative, lue après décodage des références de caractères (`java&#x09;script:` est retiré)&nbsp;; les balises non fermées sont fermées&nbsp;; `style` parmi les `attributes:` garde le CSS que Rails garde, et retire une déclaration qui peut se lire de deux façons |
| `strip_tags`, `strip_links` | `strip_tags(html)`, `strip_links(html)` | le texte sans aucune balise (ni éléments `script` et `form`)&nbsp;; le HTML sans ses balises `<a>` |
| `simple_format` | `simple_format(text, attributes = {}, sanitize: true, wrapper_tag: "p")` | `"a\nb\n\nc"` → `<p>a\n<br />b</p>\n\n<p>c</p>`, le texte étant d’abord assaini (`sanitize: false` l’affiche tel quel)&nbsp;; les attributs sont ceux de l’élément englobant, et les deux options viennent derrière&nbsp;: `simple_format(text, {}, wrapper_tag: "div")` |
| `highlight` | `highlight(text, phrases, highlighter: '<mark>\1</mark>')` | chaque expression (casse ASCII ignorée), ou ce qu’une Regexp reconnaît, hors d’une balise est entourée&nbsp;; le texte est assaini&nbsp;; un bloc lève une erreur, contrairement à Rails |
| `excerpt` | `excerpt(text, phrase, radius: 100, omission: "...", separator: "")` | `excerpt("This is an example", "an", radius: 5)` → `"...s is an exam..."`&nbsp;; nil (n’écrit rien) quand la phrase est absente |
| `word_wrap` | `word_wrap(text, line_width: 80, break_sequence: "\n")` | lignes coupées au dernier blanc qui tient |
| `mail_to`, `phone_to`, `sms_to` | `mail_to(email, name = nil, subject:, cc:, bcc:, body:, reply_to:, **attributes)` | `<a href="mailto:me@x.test?subject=Hi%20there">...</a>` |
| `cycle`, `current_cycle`, `reset_cycle` | `cycle("odd", "even", name: "default")` | la valeur suivante à chaque appel pendant un rendu&nbsp;; d’autres valeurs recommencent le cycle |
| `link_to_if`, `link_to_unless`, `link_to_unless_current` | `link_to_if(condition, name, url, **attributes)` | le lien, ou le nom seul (échappé)&nbsp;; un bloc écrit ce qui remplace le lien |
| `form_for`, `form_tag`, `fields_for`, `fields` | `form_for(record, as:, url:, html: {}) do \|f\| ... end`, `form_tag(url, method:) do ... end`, `fields_for(:person, record) do \|f\| ... end` | les formes plus anciennes de `form_with` dans Rails, et un builder dont les champs se nomment `person[...]` hors d’un formulaire ([Formulaires](#forms)) |
| `number_with_delimiter` | `number_with_delimiter(n, delimiter: ",", separator: ".", minor_units: 0)` | `1234567` → `"1,234,567"`&nbsp;; `-1000` → `"-1,000"`&nbsp;; `1234.5` → `"1,234.5"` |
| `number_with_precision` | `number_with_precision(n, precision: 3, delimiter: "", separator: ".", strip_insignificant_zeros: false, minor_units: 0)` | `111.2345` → `"111.235"`&nbsp;; `precision: 0` → `"111"` |
| `number_to_human` | `number_to_human(n, precision: 3, units: {}, format:, delimiter:, separator:, minor_units: 0)` | `1234` → `"1.23 Thousand"`, `1234567` → `"1.23 Million"`&nbsp;; `units: { thousand: "K" }` remplace le nom d’une unité (`unit`, `thousand` … `quadrillion`) |
| `number_to_percentage` | `number_to_percentage(n, precision: 3, format: "%n%", delimiter: "", separator: ".")` | `100` → `"100.000%"` |
| `number_to_currency` | `number_to_currency(n, unit: "$", precision: 2, format: "%u%n", delimiter: ",", separator: ".", minor_units: 0)` | `1234.5` → `"$1,234.50"`&nbsp;; `1999` avec `minor_units: 2` → `"$19.99"`&nbsp;; un nombre négatif écrit `-` avant le format |
| `number_to_human_size` | `number_to_human_size(n, precision: 3, delimiter:, separator:)` | `1234` → `"1.21 KB"` (base 1024)&nbsp;; `1` → `"1 Byte"` |
| `time_ago_in_words` | `time_ago_in_words(time)` | Tranches à la Rails, sans précision à la seconde&nbsp;: `"less than a minute"` … `"about 1 hour"` … `"3 days"` … `"about 1 year"`, tirées du `datetime.distance_in_words` de la locale (en japonais `"2分"`) |
| `distance_of_time_in_words` | `distance_of_time_in_words(from, to = 0, include_seconds: false, scope:, locale:)` | les mêmes tranches entre deux Time, Date ou nombres de secondes, dans n’importe quel ordre&nbsp;: deux heures d’écart → `"about 2 hours"` |
| `content_for` / `content_for?` | `content_for(:key) do...end`, `content_for(:key, "text")`, `content_for?(:key)` | voir [Layouts, `yield`, `content_for`, partiels](#layouts-yield-content_for-partials) |
| `capture`, `concat`, `provide` | `capture do ... end`, `concat(text)`, `provide(:key, "text")` | ce qu’un bloc a affiché, comme valeur&nbsp;; un affichage depuis une balise `<% %>`&nbsp;; `content_for` d’un seul texte |
| `j`, `escape_javascript`; `u`, `url_encode`; `html_escape` | `j(text)` | un texte pour une chaîne JavaScript, pour une URL, et `h` sous son nom long |
| `request`, `response`, `controller`, `controller_name`, `controller_path`, `action_name` | `request.path`, `request.headers["Accept"]` | une liste fixe de lecteurs de cette requête&nbsp;; les trois derniers sont des textes. `session`, `cookies` et `headers` n’y sont pas&nbsp;: donnez la valeur au template, ou écrivez une [`helper_method`](requests.md#concerns-and-helper_method) |
| `csrf_meta_tags` / `csrf_token` | | vide / absent sans session de contrôleur |
| `csp_meta_tag` / `content_security_policy_nonce` | | `<meta name="csp-nonce" content="...">` / le nonce seul, le nonce de la [Content Security Policy](requests.md#content-security-policy-force_ssl-and-hosts) de cette requête&nbsp;; `""` quand aucune politique ne s’applique |
| `javascript_tag` | `javascript_tag(nonce: true) do ... end`, `javascript_tag(js, **attributes)` | le contenu dans un `<script>`, entre les lignes de commentaire CDATA de Rails (non échappé&nbsp;: n’y mettez jamais de données de la requête), avec le nonce quand `nonce: true` et qu’une politique s’applique. Pour du JSON, écrivez `tag.script` |
| `asset_path`, `image_path`, `asset_url`, `path_to_image`, ... | `asset_path("logo.svg")`, `image_url("logo.svg", host:, protocol:)` | `/assets/logo-1a2b3c4d.svg` (voir [Assets](assets.md#helpers))&nbsp;; une URL ou un chemin commençant par `/` est renvoyé tel quel |
| `stylesheet_link_tag` | `stylesheet_link_tag("application", media:, nonce:, data: {...})` | `<link rel="stylesheet" href="/assets/application-1a2b3c4d.css">` (`.css` ajouté s’il manque)&nbsp;; toute autre option est écrite comme attribut |
| `javascript_include_tag` | `javascript_include_tag("legacy", nonce:, defer: true)` | `<script src="/assets/legacy-1a2b3c4d.js"></script>` (`.js` ajouté s’il manque)&nbsp;; toute autre option est écrite comme attribut |
| `image_tag` | `image_tag(source, alt:, size:, srcset:, **attributes)` | `<img src="/assets/logo-1a2b3c4d.svg" alt="Logo" width="16" height="16">` pour `size: "16x16"` (ou `"16"`), qui lève une erreur à côté de `width:` ou `height:`&nbsp;; aucun `alt` n’est inventé, `alt: ""` est écrit |
| `video_tag`, `audio_tag`, `picture_tag`, `favicon_link_tag`, `preload_link_tag`, `auto_discovery_link_tag` | `video_tag("intro.mp4", controls: true)` | les balises de Rails, avec ses arguments |
| `javascript_importmap_tags` | `javascript_importmap_tags(entry = "application")` | l’import map, un lien `modulepreload` par pin préchargé et `import "application"`, chacun avec le nonce quand une politique s’applique ([Assets](assets.md#the-import-map))&nbsp;; a besoin d’une requête |
| `flash`, `notice`, `alert` | | à la manière d’un `Hash`&nbsp;: `flash[:notice]`&nbsp;; `notice` et `flash.notice` sont le même message, `alert` et `flash.alert` celui de `:alert`. Une variable locale ou un helper à vous nommé `notice` ou `alert` passe d’abord |
| `params` | | les `Cybertrain::Params` courants |
| `request_path` | | le chemin courant, `""` sans contrôleur |
| `url_for` | `url_for(target, format:, anchor:, k: v)` | `String` tel quel, `Model` → route de membre, `[parent, child]` → route imbriquée, `[:admin, record]` → route dans un namespace, `:articles` → la route de ce nom, `url_for(action: :index)` → cette action, du contrôleur de la requête sauf s’il est donné&nbsp;; `host:` donne l’URL entière&nbsp;; les autres mots-clés sont ajoutés comme un helper de chemin les ajoute (`url_for("/x", format: :csv)` → `/x.csv`) |
| `current_page?` | `current_page?(path, check_parameters: false, method:)` | si cette requête GET ou HEAD vise `path` (à une barre oblique finale près&nbsp;; avec une query dans `path`, la query doit aussi correspondre)&nbsp;; un enregistrement ou un Array passe par `url_for`&nbsp;; faux pour toute autre méthode&nbsp;; a besoin d’une requête&nbsp;; `method:` demande d’autres méthodes (un Symbol ou une liste), et `controller:` avec `action:` peut remplacer `path` |
| `paginate` | `paginate(page, path, param:)` | `page` est un `Cybertrain::Page` (issu de `Relation#page`)&nbsp;; rend `<nav class="pager">` avec «&nbsp;Newer&nbsp;» (`rel="prev"`), `<span class="pager-current">Page N</span>` et «&nbsp;Older&nbsp;» (`rel="next"`), un lien étant omis quand la page correspondante n’existe pas. Chaque lien est `path` plus la chaîne de requête de la requête courante avec `page` remplacé (supprimé pour la page 1), réencodée et échappée pour le HTML&nbsp;; un `path` avec sa propre `?query` utilise plutôt celle-ci. Un `Page` répond aussi à `number`, `per`, `row_offset`, `next?`, `prev?`, `next_number`, `prev_number` dans un template (`<% if @page.next? %>`). Un `Cybertrain::KeysetPage` (issu de `Relation#keyset_page`) rend «&nbsp;First&nbsp;», sauf sur la première page, et «&nbsp;Older&nbsp;» avec `after` à la place de `page`&nbsp;; il répond à `per`, `next?`, `next_cursor` et `first?`. `param:` (String ou Symbol) nomme un autre paramètre que `page` ou `after`, pour une page où ce nom est déjà pris ou qui contient deux listes ([Pagination](models.md#pagination)) |
| `*_path` / `*_url` | par ex. `post_path(post)`, `posts_path(page: 2, format: :json)` | générés par l’application, résolus via `Cybertrain::Views.url_resolver`&nbsp;; les mots-clés vont dans la chaîne de requête, `format:` ajoute l’extension et `anchor:` le fragment ([Redirections et chaînes de requête](requests.md#redirects-and-query-strings)) |
| `tag` | `tag.div(content, attrs) do ... end` | le constructeur tag&nbsp;: voir [Le constructeur tag](#the-tag-builder) |
| `content_tag` | `content_tag(name, content = nil, attrs, escape = true)`, ou avec un bloc `do` | `content_tag "p", "<i>", class: "n"` → `<p class="n">&lt;i&gt;</p>`&nbsp;; les mêmes règles que `tag` |
| `safe_join` | `safe_join(array, sep = "")` | joint en une `SafeString`&nbsp;; chaque élément, ceux des listes qu’il contient aussi, et le séparateur sont échappés sauf s’ils en sont une&nbsp;: `safe_join([tag.b("a"), "<"], " ")` → `<b>a</b> &lt;` |
| `class_names`, `token_list` | `class_names(*values)` | `class_names`/`token_list` de Rails&nbsp;: les mots des Strings et des Symbols, des Arrays (imbriqués aussi) et de chaque clé de Hash dont la valeur est vraie, chaque mot une fois&nbsp;; les arguments nommés forment un Hash de plus&nbsp;: `class_names("btn", active: @on, big: false)` → `"btn active"` |
| `dom_id` | `dom_id(record, prefix = "")` (le préfixe est positionnel, comme dans Rails) | `"article_12"`, `"new_article"` pour un enregistrement non sauvegardé, `dom_id(@article, "edit")` → `"edit_article_12"` (`Cybertrain::Html.dom_id` en Ruby) |
| `dom_class`, `dom_target` | `dom_class(record, prefix = nil)`, `dom_target(record, :comments)` | `"article"`, avec un préfixe `"edit_article"`&nbsp;; les `dom_id` et les textes en un seul id, `"article_12_comments"` |
| `field_id`, `field_name` | `field_id(:post, :title, :hint, index:, namespace:)`, `field_name(:post, :tags, multiple: true, index:)` | l’`id` et le `name` d’un champ de formulaire, hors du formulaire&nbsp;: `"post_title_hint"`, `"post[tags][]"` |
| `to_sentence` | `to_sentence(list, words_connector:, two_words_connector:, last_word_connector:, locale:)` | `"a, b, and c"` avec les mots de la locale, chaque élément échappé&nbsp;; `list.to_sentence` donne la même chose en texte |
| `escape_once` | `escape_once(text)` | `h` qui laisse les entités du texte&nbsp;: `"1 < 2 &amp; 3"` → `1 &lt; 2 &amp; 3` |
| `turbo_stream_from` | `turbo_stream_from(*stream, streams: [], ws: false, **attributes)` | un `<turbo-stream-source>` qui abonne la page au flux que les arguments nomment ensemble (des Strings, des Symbols et des enregistrements&nbsp;: `turbo_stream_from @article, :comments` est `"articles:12:comments"`)&nbsp;; `streams:` prend à la place une liste de flux&nbsp;; `ws: true` donne une URL `ws://`/`wss://` et exige une requête&nbsp;; les autres options sont des attributs. Voir [Temps réel](realtime.md#turbo-streams) |
| `signed_stream_name` | `signed_stream_name(*stream, streams: [])` | le jeton signé seul, pour du JavaScript écrit à la main |
| `stream_source_path` | `stream_source_path(*stream, streams: [], mode: "json")` | le chemin du point d’entrée des flux avec le jeton et `mode=json` (ou `"raw"`) |
| `turbo_frame_tag` | `turbo_frame_tag(*ids, src:, **attributes) do ... end` | `<turbo-frame id="article_3" src="...">...</turbo-frame>`&nbsp;; un enregistrement donne son `dom_id`, et avec un préfixe derrière lui `edit_article_3` (`turbo_frame_tag @article, "edit"`)&nbsp;; plusieurs noms sont joints par `_`. Sans id, ou avec `id:`, une erreur est levée |
| `turbo_stream` | `turbo_stream.replace(target, content, partial:, locals:, method:)`, `.update(target, html:)`, `.append(target) do ... end`, `.prepend`, `.before`, `.after`, `.remove(target)`, `.replace_all(selector, ...)` (`_all`), `.refresh` | un élément `<turbo-stream action="...">`, pour un template `*.turbo_stream.erb`&nbsp;; la cible est un id DOM, un enregistrement ou `[record, :prefix]`, et un sélecteur CSS pour les formes `_all`&nbsp;; au plus un parmi un second argument, un bloc, `partial:` (avec `locals:` ou `collection:`), `template:` et `html:` |
| `turbo_stream_action_tag` | `turbo_stream_action_tag(action, target:, targets:, template:, **attributes)` | l’élément d’une action quelconque, pour vos propres actions |
| `turbo_refreshes_with` | `turbo_refreshes_with(method: :morph, scroll: :preserve)` | la façon dont Turbo rafraîchit la page, dans le `<head>` du layout (`content_for :head`) |
| `turbo_exempts_page_from_cache`, `turbo_exempts_page_from_preview`, `turbo_page_requires_reload` | `turbo_exempts_page_from_cache` | la façon dont Turbo met en cache, prévisualise et recharge la page, dans le `<head>` du layout |
| `cache` | `cache key, expires_in:, skip_digest: do ... end`&nbsp;; `cache_if cond, key do`, `cache_unless cond, key do` | le HTML du bloc, stocké sous `views/<gabarit>:<empreinte>/<clé>` et répondu depuis le cache tant que la clé tient ([Mise en cache de fragments](background-and-operations.md#fragment-caching)) |
| `time_tag` | `time_tag(time, text = nil, format:, zone:, **attributes)`, ou avec un bloc | `<time datetime="2026-11-10T12:00:00Z">November 10, 2026 12:00</time>`&nbsp;; une Date donne `2026-11-10`&nbsp;; sans `format:`, le texte est le format `:long` de la locale&nbsp;; `format:` est un nom de format (`:short`, `:long` ou tout autre que contiennent les dictionnaires), formaté par `l` dans la locale de la requête, ou une String strftime (avec les noms anglais des jours et des mois&nbsp;; une directive inconnue lève une erreur, de même qu’une largeur ou un drapeau que strftime lirait autrement&nbsp;: `%6L`, utilisez `%6N`&nbsp;; `:` seulement dans `%:z`&nbsp;; pas de drapeau de remplissage sur `%F %T %D %R %r %c %x %X %v`&nbsp;; une largeur sur un nombre remplace son remplissage, `%5e` donne `"    5"`) |

Chaque argument texte d’un helper suit une seule règle&nbsp;: une `SafeString` passe sans être échappée, tout le reste est échappé — `link_to raw('<b>raw</b>'), post` affiche la balise gras littéralement, mais `link_to post.title, post` l’échappe.

Les six helpers numériques sont ceux de `Cybertrain::NumberHelper`, que le code Ruby appelle comme des fonctions de module avec les mêmes mots-clés (`Cybertrain::NumberHelper.number_to_currency(price, unit: "€")`). Ils prennent un Integer, un Float ou une String numérique (les colonnes décimales sont des Float) et arrondissent au demi supérieur sur les chiffres de son texte décimal, si bien que le résultat est le même sur les deux runtimes&nbsp;; toute autre valeur lève `ArgumentError` (`"number_with_delimiter: \"abc\" is not a number"`), tout comme une précision hors de 0 à 100. Dans un template, `nil` donne `""` (une colonne décimale nullable s’affiche vide, comme dans Rails)&nbsp;; `Cybertrain::NumberHelper` appelé depuis Ruby lève toujours `ArgumentError` pour `nil` (`"number_with_delimiter: nil is not a number"`). Dans un template, les valeurs par défaut viennent de la locale de la requête (`number.*` dans les dictionnaires&nbsp;: le `number_to_currency(1234)` japonais donne `"1,234円"`), et un mot-clé donné l’emporte&nbsp;; depuis Ruby ce sont les valeurs anglaises montrées plus haut. Quatre d’entre eux, `number_with_delimiter`, `number_with_precision`, `number_to_human` et `number_to_currency`, prennent aussi `minor_units: n` pour un nombre qui compte des centimes ou l’équivalent&nbsp;: sa virgule se déplace de `n` chiffres vers la gauche, sur les chiffres, si bien qu’un Integer de n’importe quelle taille s’affiche exactement. Rien d’autre ne change&nbsp;: `precision:` garde sa propre valeur par défaut, donc dans une locale dont la devise n’a pas de décimales (ja) les dollars demandent aussi `precision: 2`.

### Liens et boutons

- Les helpers prennent les arguments de Rails 8.1 et écrivent son HTML&nbsp;: une option que Rails écrit comme attribut est un attribut. Une option inconnue d’un helper qui n’écrit pas d’attributs, comme `truncate`, lève une `ArgumentError` qui la nomme.
- **Les noms.** `data_confirm: "Sure?"` sur un lien ou un `button_to` donne `data-confirm="Sure?"`. Tout autre nom garde son tiret bas, comme dans Rails&nbsp;: écrivez `data: { turbo_frame: "f" }`, et non `data_turbo_frame:`.
- **Un lien avec une méthode.** `link_to "Delete", @post, data: { turbo_method: :delete }` est l’écriture de Turbo, `method: :delete` celle de rails-ujs. Sans ce JavaScript, l’un comme l’autre est un simple lien GET&nbsp;: préférez `button_to`.
- **`button_to`** d’un enregistrement sauvegardé envoie PATCH, sauf si `method:` dit autre chose. `params:` devient des champs cachés, `form:` donne les attributs du formulaire et `form_class:` sa classe.
- **Les adresses.** Un enregistrement non sauvegardé mène à sa collection (`/posts`), et `nil` à l’action de la page elle-même.
- **Ce qu’une requête peut nommer.** `method`, `remote`, `params`, `form` et `authenticity_token` doivent être écrits comme des Symbols&nbsp;: un `**hash` avec la clé texte `"method"` est une erreur.
- **Les assets.** `stylesheet_link_tag` avec `:app` ou `:all`, `integrity: true`, `preload_links_header: true` et un `host:` avec `%d` lèvent une erreur&nbsp;: nommez chaque feuille de style, écrivez l’empreinte elle-même et un seul hôte. Aucun en-tête `Link` n’est envoyé.
- **Ce qui n’existe pas.** `json_escape`, `cdata_section`, `number_to_phone`, les options `significant:`, `locale:` et `negative_format:` des helpers de nombres, et `render` avec `template:` ou `variants:` dans un template.

### Formulaires

```erb
<%= form_with model: @post, class: "wide" do |f| %>
  <%= f.label :title %>
  <%= f.text_field :title, autofocus: true %>
  <%= f.submit %>
<% end %>
```

- `form_with`, `form_for` et `form_tag` prennent les options de Rails, dont `html:`, `namespace:`, `index:`, `format:` et `authenticity_token:`. Toute autre est un attribut du formulaire. Sans bloc, ils écrivent la balise ouvrante, sauf `form_for`, qui en exige un.
- Sans `model:` ni `url:`, `form_with` envoie à la page où il se trouve.
- Un champ de fichier suffit à rendre son formulaire `multipart/form-data`. `multipart: true` ne sert que pour un `<input type="file">` écrit en HTML.
- Un formulaire avec un nom et sans enregistrement (`scope: :post`, `form_for :post`, `fields_for :post`) montre les valeurs de `@post` s’il existe.
- Les balises sans builder sont aussi celles de Rails&nbsp;: `text_area_tag`, `radio_button_tag`, `file_field_tag`, `button_tag`, `field_set_tag`, `image_submit_tag`, `email_field_tag` et les autres `*_field_tag`, `grouped_options_for_select` et `option_groups_from_collection_for_select`. `time_zone_options_for_select` et `weekday_options_for_select` n’existent pas.

Le jeton CSRF est un champ caché de chaque formulaire qui n’est pas GET&nbsp;:

- Un formulaire vers un autre site n’en reçoit pas, alors que Rails l’envoie&nbsp;: un autre hôte, sous-domaine de l’application compris, ou une adresse que les navigateurs peuvent lire ainsi. Un jeton à vous, `authenticity_token: "text"`, est toujours écrit.
- `form_for ..., remote: true` garde le jeton, que Rails omet.
- `formaction:` sur un bouton dans un formulaire ne retire pas le jeton du formulaire, comme dans Rails. Ne prenez jamais cette adresse dans une requête.

Ce qui lève une erreur, avec un message qui dit quoi écrire&nbsp;: `model: nil`, `builder:`, `action:`, `as:` et `remote:` dans `form_with`, et `scope:`, `model:` et `local:` dans `form_for`, ainsi que ses `class:` et `id:`, qui vont dans `html:`.

### Le constructeur tag

`tag` s’évalue en un constructeur (`Cybertrain::Html::TagBuilder`)&nbsp;; toute méthode appelée dessus est un élément, rendu par `Cybertrain::Html.tag` (appelable aussi depuis Ruby&nbsp;: `Html.tag("a", { href: "/x" }, "Go")`)&nbsp;:

```erb
<%= tag.div(class: "card") do %>
  <%= tag.h2 @article.title, id: dom_id(@article) %>
<% end %>
<%= tag.input type: "text", name: "q", disabled: true %>   <%# <input type="text" name="q" disabled="disabled"> %>
<%= tag.path d: "M0 0 L10 10" %>                         <%# <path d="M0 0 L10 10" /> %>
<%= tag.my_widget data: { turbo_frame: "f" } %>          <%# <my-widget data-turbo-frame="f"></my-widget> %>
```

- `<%= tag %>` seul n’affiche rien.
- Le nom de l’élément est le nom de la méthode avec `_` changé en `-`. Un nom avec d’autres signes passe par `content_tag`&nbsp;: majuscules, `:`, `_` et `.` y sont permis (`content_tag "foreignObject"`), un autre caractère est une erreur (`"invalid element name 'a b'"`).
- Le contenu est l’unique argument positionnel (échappé sauf s’il s’agit d’une `SafeString`, donc `tag.script("alert(1)")` affiche son texte échappé) ou la **sortie** du bloc (`do ... end`, ou `{ expr }` dont la valeur est affichée échappée)&nbsp;; le bloc l’emporte. Sans l’un ni l’autre, `tag.div` donne `<div></div>`.
- Les éléments vides (`area base br col embed hr img input link meta source track wbr`) se rendent sans balise fermante&nbsp;; leur donner un contenu ou un bloc est une erreur (`"br is a void element"`).
- Les attributs sont les arguments nommés, écrits comme Rails les écrit. `nil` omet l’attribut, et `false` aussi là où HTML a un attribut booléen (`disabled`, `hidden`)&nbsp;; `title: false` donne `title="false"`. Un attribut booléen présent s’écrit `disabled="disabled"`.
- Un Array est joint par des espaces, et `class:` prend ce que prend `class_names` (`class: ["btn", { active: @on }]`). Les Hashs `data:` et `aria:` donnent `data-key="v"` / `aria-key="v"`, les tirets bas changés en tirets.
- Sous `data:`, une String, un Symbol et un nombre sont écrits tels quels, et tout le reste en JSON&nbsp;: `data: { ids: [1, 2] }` donne `data-ids="[1,2]"`.
- Chaque valeur est échappée une fois&nbsp;: une `SafeString` garde ses entités, et ses `"` deviennent `&quot;`. `escape: false` sur `tag.x` n’échappe rien&nbsp;; sur `content_tag` c’est un attribut, comme dans Rails, dont le quatrième argument joue ce rôle.
- Deux choses lèvent une erreur là où Rails écrit quelque chose&nbsp;: un Hash pour un autre attribut que ceux-là (`"attribute 'style' cannot be a Hash"`), et un nom qu’aucun attribut ne peut porter (`"invalid attribute name 'data-a b'"`). `"@click"` est permis.

### FormBuilder (`f` dans `form_with ... do |f|`)

Chaque méthode renvoie une `SafeString`&nbsp;; une méthode non listée est une `RuntimeError` (`"undefined method 'color_wheel' for FormBuilder"`).

| Méthode | Rendu |
| --- | --- |
| `f.label :title` / `f.label :title, "Text"` | `<label for="post_title">Title</label>` — le texte par défaut est l’attribut humanisé (`published_at` → «&nbsp;Published at&nbsp;», `author_id` → «&nbsp;Author&nbsp;»)&nbsp;; un texte explicite est échappé sauf s’il est une `SafeString`&nbsp;; un bloc écrit le contenu et reçoit `label.translation`, le texte par défaut |
| `f.text_field :title` (aussi  `email_field`, `password_field`, `number_field`, `date_field`, `datetime_field`, `datetime_local_field`, `month_field`, `week_field`, `phone_field`, `time_field`, `range_field`, `color_field`, `search_field`, `telephone_field`, `url_field`, `hidden_field`) | `<input type="..." name="post[title]" id="post_title" value="...">`&nbsp;; `password_field` n’émet jamais `value=`&nbsp;; `telephone_field` est `type="tel"`&nbsp;; un Time est écrit comme le lit le navigateur (`2026-11-10`, `2026-11-10T12:00:00`, `12:00:00.000`) |
| `f.select :status, ["draft", "published"]` (aussi  `include_blank:`, `prompt:`, `selected:`, `disabled:`, `multiple:`) | `<select name="post[status]" id="post_status">` avec une `<option>` par choix, la valeur actuelle sélectionnée&nbsp;; les choix sont des valeurs, des paires `[text, value]`, ou un Hash ou des groupes `[label, [choices]]` pour `<optgroup>`&nbsp;; `multiple: true` le nomme `post[status][]` et écrit d’abord un input caché vide&nbsp;; les attributs sont dans un Hash derrière les options (`f.select :status, list, { prompt: "-" }, { class: "wide" }`) ou parmi elles&nbsp;; un bloc écrit lui-même les `<option>` |
| `f.collection_select :author_id, @authors, :id, :name` | un `<select>` avec une `<option>` par enregistrement, sa valeur et son texte lus depuis les deux méthodes&nbsp;; `f.grouped_collection_select :city_id, @countries, :cities, :name, :id, :name` a un `<optgroup>` par enregistrement |
| `f.fields_for :address, record do \|af\| ... end` | un constructeur du même formulaire dont les champs sont nommés `post[address][street]` / `id="post_address_street"` et lisent `record` (aucune valeur sans lui)&nbsp;; pour une association dont le modèle [accepte les attributs imbriqués](associations.md#nested-attributes), les champs sont nommés `post[comments_attributes][0][body]`, le bloc se répète pour chaque enregistrement et un enregistrement sauvegardé reçoit un champ caché `id`&nbsp;; `f.fields :address, model: record` en est la forme courte, avec les mots-clés de `form_with` |
| `f.collection_check_boxes :tag_ids, @tags, :id, :name` / `f.collection_radio_buttons :author_id, @authors, :id, :name` | un champ caché vide (`include_hidden: false` l’omet), puis par enregistrement un `<input type="checkbox" name="post[tag_ids][]">` (ou `radio`, `name="post[author_id]"`) et son `<label>`&nbsp;; cochées sont les valeurs de `checked:` (une ou un Array) ou de l’attribut&nbsp;; un bloc reçoit chaque élément (`box.check_box`, `box.label`, `box.text`, `box.value`, `box.object`) et l’écrit |
| `f.date_select :published_on` (aussi `datetime_select`, `time_select`) | des select nommés `post[published_on(1i)]` (année), `(2i)` (mois, noms anglais sauf `use_month_numbers: true`), `(3i)` (jour), et pour l’heure `(4i)` (heure) et `(5i)` (minute)&nbsp;; `start_year:`, `end_year:` (5 ans autour de la valeur par défaut), `include_blank:`, `discard_day:`, `minute_step:`&nbsp;; `time_select` garde la date dans des champs cachés. `params.permit(:published_on)` (et `expect`) réassemble les parties en `"2026-03-07"` ou `"2026-03-07 09:30:00"` (nil quand une partie de la date est vide) — Rails le fait quand le modèle les affecte |
| `f.radio_button :status, "draft"` | `<input type="radio" name="post[status]" id="post_status_draft" value="draft">`, coché quand la valeur correspond (`checked:` prend le dessus) |
| `f.file_field :cover` (aussi `accept: "image/*"`, `required: true`) | `<input type="file" name="post[cover]" id="post_cover">` — jamais de `value=`, et l’attribut n’a pas besoin d’être une colonne&nbsp;; son formulaire devient multipart de lui-même&nbsp;; `multiple: true` le nomme `post[cover][]` avec `multiple="multiple"` après un champ caché vide (`include_hidden: false` l’omet), lu par `attachables` ([Fichiers attachés](attachments.md#attached-files))&nbsp;; `direct_upload: true` ajoute le `data-direct-upload-url` de Rails |
| `f.text_area :body`, `f.textarea :body, size: "40x5"` | `<textarea name="post[body]" id="post_body">\n...</textarea>` (`\n` initial, comme le fait Rails — les navigateurs absorbent le premier saut de ligne) |
| `f.check_box :published`, `f.checkbox`, `f.check_box :role, {}, "admin", "member"` | un input caché `value="0"` puis la vraie case à cocher, de sorte qu’une case non cochée envoie quand même `"0"`&nbsp;; `include_hidden: false` omet l’input caché&nbsp;; les deux derniers arguments sont les valeurs envoyées pour une case cochée et non cochée |
| `f.submit` / `f.submit "Text"` | texte par défaut `"Create Post"`/`"Update Post"` (selon `persisted?`), `"Save Post"` pour un formulaire qui n’a qu’un nom, ou `"Save changes"`&nbsp;; il porte `data-disable-with`, que `data: { disable_with: false }` omet |
| `f.button` / `f.button "Text", class: "x"` / `f.button do ... end` | un `<button type="submit">` avec le texte de `f.submit`&nbsp;; `f.button :draft, value: "1"` envoie `post[draft]` |
| `f.object`, `f.object_name`, `f.id`, `f.index`, `f.field_id(:title, :hint)`, `f.field_name(:title)` | l’enregistrement, le nom, l’`id` et l’index du formulaire, et l’`id` (`post_title_hint`) et le `name` (`post[title]`) d’un champ |

Avec un modèle, la valeur d’un champ est la colonne du modèle de ce nom, ou à défaut sa méthode de vue (une méthode publique sans argument de `app/models/<model>.rb`, comme la trouverait le `public_send` de Rails). Les champs sont nommés `post[title]`/`id="post_title"` (avec `Inflector.underscore(model.model_name)` comme portée)&nbsp;; `form_with(..., scope: :q)` utilise plutôt `q[title]`/`id="q_title"`&nbsp;; avec `form_with(url: ...)` et sans modèle ni portée, le nom d’attribut nu est utilisé pour les deux. Chaque valeur d’attribut et chaque texte d’option est échappé une fois (une `SafeString` telle quelle, sauf que dans un attribut ses `"` deviennent `&quot;`, comme dans Rails, pour qu’elle ne puisse pas fermer les guillemets).

Tout autre mot-clé est un attribut du champ, écrit comme l’écrit [le builder de balises](#the-tag-builder), et peut se trouver dans un Hash à part. `id:`, `name:`, `value:` et le `for:` d’un label remplacent ceux que le formulaire calcule.

Quand l’attribut a des erreurs, son label et son champ se trouvent chacun dans un `<div class="field_with_errors">`&nbsp;; les champs cachés et les boutons, non. Le `<div>` va à la ligne&nbsp;: pour garder un label à côté de son champ, il faut un style, `.field_with_errors { display: contents; }`.

Ce qui diffère de Rails&nbsp;:

- `object:`, `skip_default_ids:` et `allow_method_names_outside_object:` sur un champ lèvent une erreur, de même que `year_format:` et consorts sur une sélection de date, et `autosave: true` de `search_field`.
- `f.weekday_select` et `f.time_zone_select` n’existent pas.
- Un mot-clé de `f.select` qui n’est pas une option devient un attribut&nbsp;; Rails l’ignore.
- Une option que `form_with` ou `form_for` ne connaît pas devient un attribut du formulaire&nbsp;; Rails l’ignore. `cybertrain check` avertit quand elle a presque le nom d’une option, comme `modle:`.
- L’input caché d’un select `multiple:` reste hors du `<div>` d’une erreur.
- Un builder imbriqué dans un formulaire sans nom nomme ses champs `tags[name]`&nbsp;; Rails écrit `[tags][name]`.

## Helpers de l’application

Un module sous `app/helpers/` est un module de helpers, comme dans Rails&nbsp;: chacune de ses méthodes publiques peut être appelée depuis n’importe quel template, sans receveur.

```ruby app/helpers/prices_helper.rb
module PricesHelper
  def price(value, unit: "USD", precision: 2)
    amount = Cybertrain::Cast.float(value).round(Cybertrain::Cast.int(precision))
    Cybertrain::Html.tag("span", { class: "price" }, "#{amount} #{unit}")
  end

  def panel(title, &block)
    Cybertrain::Html.tag("section", { class: "panel" }, Cybertrain::Html.safe_join([Cybertrain::Html.tag("h2", {}, title), yield]))
  end
end
```

```erb
<%= price @item.cost %>                  <%# <span class="price">12.5 USD</span> %>
<%= price @item.cost, unit: "EUR" %>
<%= panel "Totals" do %><p><%= @total %></p><% end %>
```

- **Dispatch généré.** Les templates ne peuvent pas faire de `send`, donc `spin run gen` lit `app/helpers/**/*.rb` comme du texte ([Ce que lit le générateur](how-it-works.md#what-the-generator-reads)) et écrit `gen/helpers.rb`&nbsp;: une classe `ApplicationHelpers` qui inclut chaque module (et les helpers de route) et un `case` sur les noms des helpers. Ajoutez un helper ou changez sa signature, et la compilation suivante le régénère (le serveur de développement fait les deux). `cybertrain generate helper prices` écrit un `PricesHelper` vide et un test.
- **Ce qui est un helper.** Les méthodes d’instance publiques d’un `module` (pas `def self.x`, ni les setters, ni tout ce qui suit `private` ou `protected`), quel que soit leur fichier. Un template passe des valeurs par position ou par mot-clé, donc chaque paramètre est nommé&nbsp;: `*rest`, `**opts`, `...` sont des erreurs du générateur, comme un paramètre obligatoire après un paramètre optionnel. Un helper prend au plus trois paramètres optionnels (le `case` généré a une branche par combinaison donnée, si bien qu’un mot-clé omis prend la valeur par défaut de la méthode elle-même). Un mauvais appel est une `ArgumentError` au rendu&nbsp;: `"wrong number of arguments for 'price' (given 0, expected 1)"`, `"unknown keyword 'cur' for 'price' (known: unit, precision)"`.
- **Noms réservés.** Un helper ne peut pas porter le nom d’un helper du framework (`link_to`, `render`, `tag`, `dom_id`, `params`, `content`, ...), d’une méthode de `Cybertrain::Template::Helpers` (publique ou privée&nbsp;: l’`include` la remplacerait aussi pour le framework), `yield`, ni finir par `_path` / `_url` (ce sont les helpers de route qui y répondent)&nbsp;; le même nom dans deux modules est aussi une erreur. `spin run gen` s’arrête en indiquant le fichier, la ligne et la raison.
- **Valeurs.** Les arguments arrivent comme des valeurs du template (String, Integer, Float, `nil`, un enregistrement, un Array, un Hash)&nbsp;; restreignez-les avec `Cybertrain::Cast` (`Cast.str`, `Cast.int`, `Cast.float`) avant tout calcul. Ce que renvoie un helper est affiché comme toute valeur&nbsp;: une `String` est échappée, une `SafeString` non, donc construisez le HTML avec `Cybertrain::Html.tag(name, attrs, content)`, `Html.safe_join`, `Html.class_names`, `Html.dom_id`, `Html.escape`, `Cybertrain::SafeString.of` ou les formes Ruby des helpers de lien, `link_to_path(text, path, attrs)` et `button_to_path(text, path, attrs)` (`method:` dans `attrs`).
- **Blocs.** Un helper avec un paramètre `&block` prend un bloc `do ... end`&nbsp;; `yield` (sans argument) renvoie ce que le bloc a affiché, sous forme de `SafeString`.

## Composants

Un composant est une classe à arguments nommés avec un template à côté, sur le modèle de [ViewComponent](https://viewcomponent.org)&nbsp;:

```ruby app/components/card_component.rb
class CardComponent < Cybertrain::Component
  def initialize(title:, value: 0, tone: "neutral")
    @title = title
    @value = value
    @tone = tone
  end

  def value_text = "#{@value} pts"
  def tone_class = "card--#{@tone}"
end
```

```erb app/components/card_component.html.erb
<%= tag.div(class: class_names("card", tone_class)) do %>
  <h3><%= @title %></h3><p><%= value_text %></p><%= content %>
<% end %>
```

```erb
<%= render component: "card", title: "Visitors", value: @count %>
<%= render component: "card", title: "Notes", tone: "warm" do %>
  <p><%= @note %></p>
<% end %>
```

- Le template lit les variables d’instance du composant (`@title`), ses méthodes publiques sans paramètre et ses `attr_reader` par leur nom (`value_text`&nbsp;; `title` demande un `attr_reader :title`), ses méthodes publiques avec paramètres comme des appels dont les arguments sont vérifiés comme ceux d’un helper (`label_for(user, tone: "warm")`), et `content`, ce qu’a affiché le bloc `do` (`""` sans bloc). Il se rend sans layout, peut rendre des partiels et d’autres composants, et compte pour `max_render_depth` comme un partiel. Un partiel qu’il rend voit les variables d’instance du composant, pas ses méthodes. D’une classe parente comme `ApplicationComponent` il ne voit rien&nbsp;: ni méthode, ni `attr_reader`, ni variable d’instance. Le nom d’un helper du framework l’emporte&nbsp;: `spin run gen` refuse donc une méthode publique ou un `attr_reader` du même nom (`tag`)&nbsp;; donnez-lui un autre nom, ou lisez `@tag`. Un nom de partiel sans répertoire dans le template d’un composant (`render "chip"`) est cherché sous `app/components/` (`app/components/_chip.html.erb`) ; un nom avec répertoire (`render "shared/note"`) sous `app/views/`, comme d’habitude.
- Un composant est désigné par son nom en snake_case sans `_component`, comme un partiel l’est par son chemin&nbsp;: `"card"` pour `CardComponent`, `"admin/user_row"` pour `Admin::UserRowComponent` (`app/components/admin/user_row_component.rb`). Les templates ne peuvent pas nommer de constantes.
- `spin run gen` écrit `gen/components.rb` à partir d’une analyse lexicale, comme pour les helpers&nbsp;: la ligne de classe, les affectations `@x =`, les `def` publics avec leurs paramètres (lus comme ceux d’un helper&nbsp;; un `def` qui prend un bloc, `*rest` ou `...` est refusé) et les mots-clés d’`initialize`. `initialize` ne prend que des mots-clés (au plus trois optionnels), et son template doit exister&nbsp;; un mot-clé manquant ou inconnu est une `ArgumentError` au rendu. Un composant inconnu est un `Cybertrain::Component::Unknown`&nbsp;: `` "no component 'crad' (app/components/crad_component.rb, then `spin run gen`)" ``. `content` est réservé&nbsp;: un mot-clé d’`initialize` ou une variable d’instance `@content` de ce nom serait écrasé par la sortie du bloc, donc `spin run gen` le refuse en nommant le fichier et la ligne. `app/views/components/` reste un répertoire de vues comme un autre (celui d’un `ComponentsController`)&nbsp;; seul `app/views/__components/` est réservé, les noms sous lesquels sont rangés les templates des composants.
- `cybertrain generate component card title value:integer` écrit la classe, son template et un test qui le rend avec `render_inline` et le vérifie avec `assert_select` ([Tester les flux et les composants](testing.md#testing-streams-and-components)).

### Rendre hors d’une requête

Une diffusion, un job ou un corps de mail se rendent sans requête&nbsp;:

```ruby
html = Cybertrain::Views.render_partial("articles/article", article: article)   # app/views/articles/_article.html.erb
card = Cybertrain::Views.render_component(CardComponent.new(title: "Visitors", value: 12))
```

Les deux renvoient le HTML sous forme de String, avec les helpers de l’application. Les helpers de chemin fonctionnent (`article_path(article)`), un helper `*_url` commence par `Cybertrain.url_root` (`http://localhost:3000` si `config/app.rb` ne le règle pas), les strict locals sont vérifiés, et les formulaires (`form_with`, `button_to`) se rendent sans le jeton d’authenticité (une page Turbo soumet celui de `csrf_meta_tags`). Un helper qui a besoin d’une requête lève `Cybertrain::Views::OutsideRequest` (`"csrf_token needs a request"`)&nbsp;: `csrf_token`, `csrf_meta_tags`, `params`, `flash`, `request_path`, `request`, `response`, `controller`, `controller_name`, `controller_path`, `action_name`, `current_page?`, `content_security_policy_nonce` (donc `csp_meta_tag` et un helper de balise auquel on passe `nonce: true`), `javascript_importmap_tags` et `turbo_stream_from ... ws: true`. Les liens de `paginate` ne portent que la query string propre au chemin. (Un `Cybertrain::Template::Helpers.new(nil)` nu, tel qu’un test unitaire peut en construire, y répond sans lever d’exception&nbsp;: par des valeurs vides, sauf que `javascript_importmap_tags` rend quand même ses balises&nbsp;; `turbo_stream_from ... ws: true` y lève aussi `OutsideRequest`.)

## Layouts, `yield`, `content_for`, partiels

La page est rendue d’abord, puis le layout qui l’entoure&nbsp;:

```erb
<title><%= yield :title %></title>
<%= yield %>
```

`yield` affiche la page&nbsp;; `yield :key` affiche ce qu’a recueilli `content_for :key`, ou un texte vide. Le layout lit les variables d’instance, y compris celles que la page a affectées, et les variables locales du `render locals:` du contrôleur, mais pas une variable locale affectée par la page&nbsp;: donnez-lui `@heading` ou `content_for`. Une page remplit un emplacement avec `content_for`, n’importe où dans son corps (l’ordre par rapport à `yield` n’a pas d’importance — la page est entièrement rendue avant le layout)&nbsp;:

```erb
<% content_for :title do %>Post: <%= @post.title %><% end %>
<% content_for :title, " (draft)" %>   <%# appends: calls accumulate, they don't replace %>
```

### Layouts par contrôleur

Une action se rend dans `app/views/layouts/application.html.erb` (quand il existe) sauf si son contrôleur, un parent ou un concern qu’il inclut en choisit un autre&nbsp;:

```ruby
class AdminController < ApplicationController
  layout :choose_layout                 # une méthode : un nom, false pour aucun, nil pour celui du parent

  private

  def choose_layout
    return "print" if action_name == "receipt"   # app/views/layouts/print.html.erb

    request.header("Turbo-Frame").to_s.empty? ? nil : "frame"
  end
end
```

`layout "admin"` seul nomme un layout pour toutes les actions. `spin run gen` lit la ligne `layout` (un nom entre guillemets, `false`, le Symbol d’une méthode, une lambda ou `nil`, avec `only:` / `except:`) et écrit le `controller_layout(action)` du contrôleur. **Seule la dernière ligne compte**, comme dans Rails&nbsp;: une action que son `only:` ou son `except:` écarte a le layout du parent, et `layout nil` donne le même résultat. Les lignes d’un concern comptent à son `include`. `render layout: "x"` utilise `layouts/x` pour un appel et `render layout: false` aucun&nbsp;; un `layouts/` initial est accepté (`layout "layouts/x"` vaut `layouts/x`). Une ligne `layout` ou un `render layout:` qui nomme un layout inexistant lève `Cybertrain::MissingTemplate` (`"missing layout layouts/x for AdminController"`, une classe distincte de `Cybertrain::Template::MissingTemplate`)&nbsp;; seul le layout `application` par défaut est facultatif (l’action se rend alors sans layout). Seul le html est rendu dans un layout&nbsp;; le template d’un autre format se rend sans. gen refuse une constante, un `if:` et une ligne `layout` dans une méthode de classe.

### Partiels et `render`

```erb
<%= render "form", post: @post %>
<%= render partial: "form", locals: { post: @post } %>
<%= render "comments/comment", comment: c %>
```

- Un nom nu sans `/` se résout dans le **propre répertoire du template courant** (via une clé d’env que définit la mécanique de rendu, `__template_dir`)&nbsp;: `render "form"` depuis `posts/show` cherche `posts/_form.html.erb`. Un nom contenant `/` est un chemin explicite&nbsp;; seul son dernier segment reçoit le préfixe `_` (`"comments/comment"` → `comments/_comment.html.erb`).
- Les variables locales peuvent aussi venir d’un Hash&nbsp;: `render "form", options`, ou `render "form", **options`.
- `render partial:` prend les options de Rails&nbsp;: `locals:`, `object:` et `as:` (une valeur, sous le nom du partiel ou un autre), `collection:`, `spacer_template:`, `layout:` (un partiel autour), `formats:` et `cached:`. Toute autre lève une erreur, `variants:` et `handlers:` aussi&nbsp;: `render partial: "row", post: @post` dit de mettre `post` dans `locals:`.
- Avec un bloc, le partiel est un layout&nbsp;: son `yield` affiche le bloc, et peut lui passer des valeurs.

```erb app/views/posts/_table.html.erb
<table><% posts.each do |post| %><tr><%= yield post %></tr><% end %></table>
```

```erb app/views/posts/index.html.erb
<%= render "table", posts: @posts do |post| %><td><%= post.title %></td><% end %>
<%= render layout: "box", locals: { title: "Posts" } do %><p><%= @posts.size %></p><% end %>
```

Un bloc avec `partial:` ou avec une collection est une erreur, de même qu’un `break` hors du bloc.

### Ce que voit un partiel

- Les variables d’instance, `params`, `flash`, et les variables locales qu’on lui passe. Pas les variables locales de l’appelant&nbsp;: passez `post: post`.
- Ce qu’il rend à son appelant&nbsp;: les variables d’instance qu’il affecte et son `content_for`. Ses propres variables locales finissent avec lui. Un [composant](#components) ne rend rien d’autre que son HTML.

### Collections

```erb
<%= render partial: "comment", collection: @comments, as: :comment, spacer_template: "divider" %>
<%= render @comments %>      <%# each record's comments/_comment.html.erb %>
<%= render @comment %>       <%# one record, no counter %>
<%= render component: "comment", collection: @comments %>
```

- `collection:` rend le partiel une fois par élément d’un Array ou d’une relation, qu’il charge, sous la variable locale nommée par `as:` (par défaut le nom du partiel), avec `<as>_counter` qui compte à partir de 0, les `locals:` donnés à chacun et `spacer_template:` (un partiel) entre les éléments&nbsp;; une collection vide ne rend rien et répond `nil`, si bien que `<%= render(@posts) || "None yet" %>` affiche le texte de remplacement. Un partiel à locals stricts ne reçoit le compteur que s’il le déclare, et l’élément l’emporte sur une variable locale du même nom.
- À côté du compteur, il y a `<as>_iteration`, avec `index`, `size`, `first?` et `last?`&nbsp;; un partiel à locals stricts ne le reçoit, lui aussi, que s’il le déclare. `layout:` met un partiel autour de chaque élément.
- `cached: true` garde le HTML de chaque élément dans le cache ([Cache de fragments](background-and-operations.md#fragment-caching)).
- `render @comments` choisit le partiel de chaque enregistrement d’après son modèle, `<plural>/_<singular>` (`admin/notes/_note` pour un `Admin::Note`), si bien qu’une liste peut mêler des modèles.
- Un composant dont l’unique mot-clé requis porte son nom (`CommentComponent` avec `comment:`) reçoit `CommentComponent.with_collection(items)`, et `render component: "comment", collection: @comments` le rend une fois par élément, en passant `comment_counter:` quand `initialize` le déclare. `collection:` n’accepte aucun autre mot-clé (`render component: "comment", collection: @comments, extra: 1` est une erreur qui le nomme)&nbsp;; le contenu du bloc n’est pas transmis.

### Résolution des fichiers (`engine.rb`)

`"posts/show"` et `"posts/show.html.erb"` désignent le même template. Le développement lit `app/views/` depuis le disque avec `cache: false` (un fichier est relu et réanalysé chaque fois que son mtime ou sa taille change, et cette réanalyse écrit dans le cache du moteur, si bien que le serveur de développement tourne toujours avec un seul worker et ignore `SPINEL_WORKERS`, ce que dit sa bannière de démarrage)&nbsp;; l’environnement de test lit depuis le disque avec `cache: true` (analysé une fois). Un binaire de production ne touche jamais au disque&nbsp;: `cybertrain build` lance `spin run gen -- --embed-views`, qui écrit chaque `*.erb` de `app/views/` (fichiers cachés et répertoires liés symboliquement exclus) dans `gen/views.rb`, et `Engine.embedded(sources)` analyse chaque entrée une fois, au démarrage du binaire (les messages d’erreur gardent la même forme `posts/show.html.erb:12`), si bien qu’un template avec une erreur de syntaxe arrête le démarrage au lieu de faire échouer sa page&nbsp;; un binaire dont la table est vide refuse de démarrer en production. Un template absent lève `Cybertrain::Template::MissingTemplate` — `"Missing template <full path>"` depuis le disque, `"Missing template posts/nope.html.erb (embedded)"` depuis la table.

Les recherches de fichiers résolvent la racine des vues et le chemin du template à travers les liens symboliques, et ne chargent que des fichiers ordinaires situés dans cette racine. Les chemins qui en sortent (y compris via des liens symboliques) lèvent `MissingTemplate`&nbsp;; `exists?` renvoie false pour ces chemins.

## Erreurs

Les classes d’exception, dans l’espace de noms `Cybertrain::Template` de `ast.rb` (distinctes de `::SyntaxError`/`::RuntimeError`)&nbsp;:

- **`SyntaxError`** — levée pendant l’analyse d’un template, avant que rien n’en soit exécuté. Forme&nbsp;: `"<template>:<line>: <what>"`, par ex. `"posts/show:2: 'if' without 'end'"`, `"posts/show:1: unterminated <% tag"`, `"posts/show:1: constants are not supported: 'Time'"`. Levée directement par `Engine#template` (et donc par `#render`/`#render_with_layout`) quand un fichier de page ou de layout ne s’analyse pas — jamais attrapée ni réemballée par l’interpréteur.
- **`RuntimeError`** — levée pendant l’évaluation, même forme de message, mais `<template>` est le template *en cours de rendu* (`Interpreter#render` permute `@name` à l’entrée et à la sortie) — l’erreur propre à un partiel garde le nom et la ligne du partiel, jamais ceux de l’appelant&nbsp;: `"posts/_row:1: undefined method 'bogus' for String"`.
- **`UnknownCall`** — une `RuntimeError` pour une méthode ou un helper qui n’existe pas ici, ou pour des arguments qu’une méthode ne prend pas. Un `rescue` dans un template la laisse passer ([`rescue`](#rescue)).

Toute `StandardError` ordinaire venant d’un helper ou d’un appel de méthode de `FormBuilder`/d’objet personnalisé (un simple `raise "text"`, `ArgumentError`, `KeyError`, voire une `Cybertrain::Template::RuntimeError` venant d’un `render` imbriqué) est attrapée et «&nbsp;relocalisée&nbsp;»&nbsp;: réécrite en `"<current template>:<current line>: <original message>"`, sauf si c’est déjà exactement le dernier message relocalisé (un `render` imbriqué a déjà apposé sa propre localisation, plus précise), auquel cas elle passe inchangée. Une `Cybertrain::Template::SyntaxError` levée par un helper (un partiel qui ne s’analyse pas, en plein rendu) n’est jamais réemballée — elle garde son propre message `"<partial>:<line>: ..."` et sa classe, de sorte qu’un partiel cassé est toujours signalé comme une `SyntaxError` le concernant, et non comme une `RuntimeError` concernant celui qui l’a rendu.

`Cybertrain::Views::OutsideRequest` et `Cybertrain::Component::Unknown` passent aussi sans être enveloppées, en gardant leur classe, pour que l’appelant de `Views.render_partial` puisse les rattraper.

`MissingTemplate` (`StandardError`, `engine.rb`) est levée **sans emballage**, sans préfixe `template:line`, depuis un appel de premier niveau à `Engine#template`/`#render`/`#render_with_layout` (par ex. un contrôleur qui rend un template d’action absent)&nbsp;: `"Missing template <path>"`. La même exception levée *à l’intérieur* d’un template via la recherche de partiel du helper `render` passe au contraire par la relocalisation et en ressort comme une `RuntimeError`&nbsp;: `"posts/inline:1: Missing template test/fixtures/views/posts/_nope.html.erb"`.

## Différences avec l’ERB de Rails

| ERB de Rails | Cybertrain |
| --- | --- |
| Compilé en une méthode Ruby&nbsp;; n’importe quelle méthode de n’importe quel objet fonctionne | Interprété&nbsp;: une valeur a les méthodes de la [table des méthodes par type](#per-type-method-table) |
| Constantes, heredocs, `$1`, `begin ... rescue ... end`, `def` | Rien de tout cela ([Ce qu’un template ne peut pas dire](#what-a-template-cannot-say)) |
| Un bloc ou une lambda prend des paramètres nommés et `&block` | Uniquement des paramètres positionnels |
| Après `b = a; a << "x"`, les deux String ont changé | `b` garde l’ancien texte |
| `x.typo rescue "-"` affiche `-` | L’erreur reste&nbsp;: `rescue` n’attrape pas une méthode que l’interpréteur n’a pas ([`rescue`](#rescue)) |
| Une lambda peut s’appeler elle-même des milliers de fois | Au plus 24 niveaux de blocs et de lambdas autour de l’appel d’une lambda |
| `ActiveSupport::SafeBuffer` est une sous-classe de `String` | `SafeString` est une classe à part, avec peu des méthodes d’une String |
| `form_with url: "https://other.example/"` | Le formulaire n’a pas de jeton CSRF&nbsp;; Rails y envoie celui de la session ([Formulaires](#forms)) |
| Un nom non défini est cherché dans le contexte de vue | C’est une erreur (`"undefined helper 'x'"`), sauf si c’est une variable locale ou un [helper](#helpers-and-the-form-builder) de la liste |
| `when String` | `when` prend des valeurs, des intervalles et des expressions régulières&nbsp;; une classe est une constante |
| Un attribut non déclaré/mal orthographié lève de façon fiable `NoMethodError` | Un modèle généré lève `"undefined method 'x' for Post"` (une `Template::RuntimeError`) et affiche vide un attribut existant qui vaut `nil`&nbsp;; un modèle écrit à la main qui ne redéfinit pas `attribute_or_method?` affiche un nom inconnu comme vide |
| `1 / 0` lève `ZeroDivisionError`&nbsp;; `1.0 / 0` vaut `Infinity` | Pareil, sauf que la division/le modulo d’un `Integer` par zéro lève une `Template::RuntimeError` (`"divided by 0"`)&nbsp;; la division d’un `Float` suit l’IEEE-754 (`Infinity`/`NaN`), sans erreur&nbsp;; le modulo d’un `Float` par zéro est laissé à `Float#%` (CRuby lève `ZeroDivisionError`) |
| `distance_of_time_in_words`/la pluralisation prennent en charge les locales i18n | `time_ago_in_words`, `distance_of_time_in_words`, les helpers de nombres et `time_tag` lisent le dictionnaire de la locale&nbsp;; `pluralize` n’infléchit que l’anglais ([Internationalisation](i18n.md#helpers-that-follow-the-locale)) |
| Chaque module de `app/helpers` est mélangé dans la vue&nbsp;; n’importe quelle signature&nbsp;; un helper peut en remplacer un du framework | Les modules sont analysés à la compilation en un `case` généré&nbsp;: paramètres nommés seulement, au plus trois optionnels, aucun nom de helper du framework et pas de terminaison `_path`/`_url` ([Helpers de l’application](#application-helpers)) |
| ViewComponent&nbsp;: `render CardComponent.new(title: "x")`, `with_collection`, slots | `render component: "card", title: "x"` par nom, `content` venant du bloc, `collection:` pour un composant qui porte le nom de son unique mot-clé requis&nbsp;; pas de slots ([Composants](#components), [Collections](#collections)) |
| Une option qu’un helper ne connaît pas est ignorée, comme par `truncate` ou `auto_discovery_link_tag` | Elle lève une erreur qui la nomme |
