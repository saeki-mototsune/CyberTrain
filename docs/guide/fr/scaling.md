---
description: "Faire tourner une application CyberTrain en plusieurs processus : rôles server, worker et feeds, processus sur un même port, serveurs sur MySQL."
source_sha256: dae79f1c43d05b97003759432beddf91cfd773d3189a359ef4aedc97ba76600a
---
# Plusieurs processus et serveurs

Un seul processus suffit à un premier déploiement. Cette page rassemble ce qui
change quand une application tourne en plusieurs&nbsp;: les rôles qu’un
processus peut prendre, d’autres processus sur un même serveur, et plusieurs
serveurs qui partagent une base MySQL.

## Un seul processus pour commencer

`./<app> server` fait tout par défaut&nbsp;: HTTP, le point de terminaison des
flux et, sauf avec `CYBERTRAIN_WORKER=0`, les threads des jobs, les tâches
planifiées et les flux WebSocket. Un premier déploiement n’a besoin de rien
d’autre, sur SQLite comme sur MySQL. Ajoutez des processus quand un cœur de
CPU ne suffit plus, ou quand les jobs et les flux ne doivent pas partager le
processus web.

## Rôles des processus

Le même binaire tourne dans trois rôles, depuis la même image et sur la même
base&nbsp;:

| Commande | Exécute |
| --- | --- |
| `./<app> server [PORT]` | HTTP et le point de terminaison des flux&nbsp;; aussi les jobs, les tâches planifiées et les flux, sauf avec `CYBERTRAIN_WORKER=0` |
| `./<app> worker` | Les threads des jobs et les tâches planifiées |
| `./<app> feeds [NAME...]` | Les flux WebSocket, tous ou ceux nommés |

Un découpage courant&nbsp;: des processus `server` avec `CYBERTRAIN_WORKER=0`
derrière le proxy, un ou plusieurs `worker`, et `feeds` si l’application
s’abonne à des flux. `cybertrain new` écrit les rôles dans
`config/deploy.yml` pour Kamal, celui de `worker` en commentaire tant que
`cybertrain generate job` ou `generate authentication` n’a pas ajouté le
sous-système des jobs. Le détail est dans
[Rôles des processus](background-and-operations.md#process-roles).

## Plus de processus sur un serveur

<!-- list: points -->
- **Un seul port.** Avec `CYBERTRAIN_REUSE_PORT=1`, chaque processus écoute
  avec `SO_REUSEPORT` et le noyau Linux répartit les connexions entre eux
  (macOS lie le port mais ne répartit pas). Le binaire ne lance
  pas lui-même d’autres processus&nbsp;: systemd ou l’environnement des
  conteneurs démarre chacun d’eux. Sur la
  page d’article d’`examples/blog`, un processus a servi environ 9&nbsp;100
  requêtes par seconde, deux environ 16&nbsp;000 et quatre environ 27&nbsp;600.
- **Un seul fichier SQLite.** Les processus du serveur le partagent. SQLite
  n’a qu’un écrivain&nbsp;: les lectures montent avec les processus, pas les
  écritures.
- **Jobs, tâches et flux ne tournent qu’une fois.** Chaque job est pris par
  un seul processus, et les tâches planifiées et chaque flux tournent dans un
  seul processus à la fois, le détenteur d’un bail dans `cybertrain_leases`&nbsp;;
  les autres attendent et prennent le relais quand il s’arrête
  ([Plusieurs workers, au moins une fois, l’arrêt](background-and-operations.md#several-workers-at-least-once-shutting-down)).
- **Les limites de débit sont partagées.** `rate_limit` compte dans la base,
  donc tous les processus comptent ensemble&nbsp;; seule une limite déclarée
  avec `store: :memory` compte par processus.
- **`SPINEL_WORKERS` reste à 1.** Ajoutez plutôt des processus.

Les unités systemd sont dans [docs/deploy.en.md, «&nbsp;Running several
processes&nbsp;»](../deploy.en.md#running-several-processes), et les rôles Kamal
dans [docs/deploy-kamal.md](../deploy-kamal.md).

## Plusieurs serveurs sur MySQL

Une application compilée pour MySQL (`cybertrain new --database=mysql`)
tourne sur un nombre quelconque d’hôtes qui partagent une base, et garde les
garanties qu’elle a dans un seul processus&nbsp;:

<!-- list: points -->
- **Jobs.** Chaque job est pris par un seul processus
  (`FOR UPDATE SKIP LOCKED`), et la limite `concurrency:` d’un type vaut pour
  tous à la fois. Un job tourne toujours au moins une fois&nbsp;: écrivez-le
  pour qu’il puisse sans risque tourner de nouveau.
- **Flux.** Les abonnés de chaque processus reçoivent chaque message d’un flux
  une fois et dans l’ordre des id, diffusion faite dans une transaction
  comprise ([Comment une diffusion atteint une page](realtime.md#how-a-broadcast-reaches-a-page)).
- **Tâches planifiées et flux WebSocket.** Un seul processus à la fois
  exécute les tâches planifiées, et un seul exécute chaque flux WebSocket&nbsp;;
  un autre prend le relais quand il s’arrête.
- **Heure.** Les heures du framework (le `run_at` d’un job, les heartbeats,
  les baux, l’expiration du cache) viennent de l’horloge du serveur de base
  de données, que chaque processus mesure une fois par minute&nbsp;: un hôte
  dont l’horloge dérive ne les décale donc pas.

Sur SQLite, la base est un fichier sur un seul hôte&nbsp;: restez sur un
serveur, avec autant de processus que ci-dessus.

## À prévoir

<!-- list: checklist -->
- Connexions&nbsp;: chaque processus ouvre jusqu’à `pool_size` (4) connexions,
  gardez donc le nombre de processus fois 4 sous le `max_connections` du
  serveur MySQL (151 par défaut).
- Fichiers&nbsp;: ce qui est écrit dans `storage/` reste sur le serveur qui
  l’a reçu. Avec plusieurs serveurs, gardez les fichiers attachés dans un
  [stockage compatible S3](attachments.md#s3-compatible-storage).
- Premier utilisateur&nbsp;: le jeton de configuration de `--invite-only` vit
  dans la mémoire du processus qui l’a affiché&nbsp;; créez le premier
  utilisateur (ou lancez `./<app> user EMAIL`) avant d’ajouter des serveurs.
- Horloges&nbsp;: gardez tout de même NTP&nbsp;; un processus journalise un
  avertissement quand son horloge s’écarte de plus de 5 s de celle du serveur
  de base de données.
- Transactions qui diffusent&nbsp;: gardez-les courtes. Une diffusion dont la
  transaction reste ouverte plus de 10 s ne retient plus les flux des autres
  processus, et elle est livrée en retard, hors de l’ordre des id, avec un
  avertissement.
- Un seul primaire&nbsp;: les grappes multi-primaires ne sont pas prises en
  charge. Les réplicas en lecture le sont, pour les lectures des modèles
  ([Réplicas en lecture](models.md#read-replicas)).

Les réglages de MySQL eux-mêmes, `DATABASE_URL` et TLS compris, sont dans
[Configuration, «&nbsp;MySQL&nbsp;»](configuration.md#mysql).

## Plus de copies

<!-- list: points -->
- **Kamal.** Listez plus d’hôtes sous un rôle dans `config/deploy.yml`&nbsp;;
  chaque rôle exécute la même image ([docs/deploy-kamal.md](../deploy-kamal.md)).
- **AWS Fargate et Cloud Run.** Augmentez le nombre de tâches voulu ou le
  maximum d’instances du service, une fois les points ci-dessus prévus
  ([docs/deploy-cloud.md](../deploy-cloud.md)).
- **systemd.** La partie 9 de [docs/deploy.en.md](../deploy.en.md) ajoute des
  processus sur un serveur et sépare les rôles.
- **À côté de Rails.** Avec cybertrain-rails, chaque hôte Rails fait tourner
  son propre serveur CyberTrain à côté de lui&nbsp;; sur MySQL, ils partagent
  jobs, flux, tâches planifiées et flux WebSocket comme une seule application
  ([Déployer les deux](migrating-from-rails.md#deploy-both)).
