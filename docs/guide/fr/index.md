---
source_sha256: 6e56a5c6b6040ae962634acfcbe11c8a59eb662a3f46f4fce98830c6231458db
title: Guides
description: "Les guides de CyberTrain : le tutoriel qui construit un blog pas à pas, le tutoriel avancé et un guide par domaine du framework, des modèles aux tests."
---
# Guides

Tout ce que la documentation de CyberTrain couvre au-delà de la référence de l’API&nbsp;: le tutoriel qui construit le blog pas à pas, le tutoriel avancé qui le pousse plus loin, puis un guide pour chaque domaine du framework.

<!-- list: next-list -->
- [**Tutoriel**](tutorial.md) — Construire le blog pas à pas&nbsp;: installation, scaffold des articles, validations, commentaires imbriqués sous les articles, tests
- [**Tutoriel avancé**](advanced-tutorial.md) — Pousser le blog plus loin&nbsp;: un composant et un helper, des commentaires en direct avec Turbo, un job d’arrière-plan, JSON, la connexion, une image envoyée, un build pour le déploiement
- [**Installation**](install.md) — Prérequis, la commande `cybertrain`, comment Spinel et le framework sont installés
- [**Fonctionnement**](how-it-works.md) — Génération de code à la compilation, les sous-systèmes optionnels qu’une application charge, vues interprétées, le serveur, SQLite via FFI, la boucle de développement et un tableau des différences avec Rails
- [**Modèles et base de données**](models.md) — Migrations, types de colonnes, requêtes, validations, suivi des modifications, colonnes chiffrées, transactions, reprise d’une base Rails, MySQL
- [**Associations et héritage**](associations.md) — `belongs_to`, `has_many` et `has_one` par clé étrangère ou déclaration, scopes, enregistrement d’un parent avec ses enfants, associations through, `has_and_belongs_to_many` et polymorphes, delegated types, `includes`, attributs imbriqués, héritage à table unique
- [**Fichiers attachés et texte riche**](attachments.md) — `has_one_attached` et `has_many_attached` sur les tables Active Storage de Rails, le disque ou un stockage compatible S3, `has_rich_text` avec Trix
- [**Requêtes**](requests.md) — Routage, formats et `respond_to`, concerns, paramètres forts, cache HTTP, cookies et session chiffrée, `Current`, authentification HTTP Basic, limitation du débit, Content Security Policy, `force_ssl` et contrôle des hôtes, en-têtes, chaînes de requête et corps de requête
- [**Authentification**](authentication.md) — `generate authentication`&nbsp;: connexion, inscription ou sur invitation, réinitialisation du mot de passe, confirmation, verrouillage, rester connecté, page de compte, administrateurs
- [**Agents IA et autres programmes**](agents.md) — `agent: true` sur une route, `generate agent_tokens`, un jeton par programme, ce qu’un programme peut envoyer et ce qu’il reçoit, la connexion de Claude Code et d’autres agents par MCP, le journal des appels, le document OpenAPI
- [**Assets**](assets.md) — Feuilles de style, images et JavaScript avec empreinte, `url()` en CSS, les helpers, l’import map, le service et la conservation
- [**Internationalisation**](i18n.md) — Dictionnaires dans `config/locales`, `t` et `l`, recherche paresseuse, pluriels, choix de la locale par requête, messages de validation traduits, l’anglais et le japonais fournis
- [**Configuration**](configuration.md) — `config/app.rb`, variables d’environnement, fuseaux horaires
- [**Tâches de fond et exploitation**](background-and-operations.md) — Classes de job, nouvelles tentatives, tâches `every` et `cron`, la page des jobs, les rôles de processus `worker` et `feeds`, le cache, la console, les tâches Rake de `lib/tasks`, sauvegardes, le contrôle de santé
- [**Plusieurs processus et serveurs**](scaling.md) — Les rôles `server`, `worker` et `feeds`, plusieurs processus sur un port, plusieurs serveurs sur une base MySQL, et ce qu’il faut prévoir
- [**Journaux et signalement des erreurs**](logs-and-errors.md) — La ligne de journal, les niveaux et les lignes JSON, identifiants de requête et étiquettes, `Cybertrain.error`, abonnés et filtres, l’envoi à un collecteur d’erreurs, `Notifications`
- [**Temps réel**](realtime.md) — Turbo Streams sur Server-Sent Events ou WebSocket, diffusions depuis les actions, les jobs et les flux, noms de flux signés, santé des flux
- [**HTTP sortant, flux WebSocket et e-mail**](external-services.md) — `HttpClient` avec flux, gzip et Server-Sent Events, `WebSocket.subscribe` avec minuteries et redémarrages, `Mailer` avec mail HTML et `deliver_later`, boîtes aux lettres pour le courrier entrant
- [**Tests**](testing.md) — Écrire les tests d’une application, appels sortants, jobs, journaux et rapports d’erreur, CI
- [**Vérifier une application**](check.md) — `cybertrain check`&nbsp;: les partiels, helpers, routes, actions, colonnes, méthodes et traductions qui manquent, trouvés en une seconde, pour les personnes et en JSON pour un programme ou un agent IA
- [**Migrer depuis Rails**](migrating-from-rails.md) — Faire passer une application Rails, une route à la fois avec la gem cybertrain-rails ou d’un seul coup, et ce que demande chaque fichier une fois porté
- [**Mise à jour**](upgrading.md) — Passer une application à une version plus récente&nbsp;: la procédure, étape par étape avec ses commandes, et les notes de chaque version
- [**Générateurs venant de paquets spin et de gems**](generator-gems.md) — Utiliser un générateur qu’un paquet spin ou un gem installé ajoute à `cybertrain generate`, et en écrire un
- [**Le langage de templates**](template-language.md) — Les helpers, les composants, le constructeur de formulaires et ce qu’un template peut appeler dans `app/views/**/*.html.erb`
