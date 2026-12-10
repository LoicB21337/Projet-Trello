# Analyse des résultats - Partie II

## Procédure exécutée

Les validations suivantes sont automatisées dans
`scripts/test-mongo-cluster.sh`:

1. vérification de la santé de l'API;
2. vérification des trois membres de chaque replica set applicatif;
3. lecture des copies secondaires des fixtures;
4. vérification des collections `projects` et `tasks` dans les métadonnées
   de sharding;
5. comptage des projets locaux sur chaque shard;
6. arrêt du primary du `shard1ReplSet`, attente d'une nouvelle élection,
   contrôle de l'API puis redémarrage du nœud arrêté.

Les deux replica sets de shards sont vérifiés pour leur membership.
L'initialisation et les fixtures sont rejouées automatiquement et de
manière idempotente par `mongo-init`.

## Observations constatées

- Docker 29.9.3 et Docker Compose v5.7.0 ont démarré toute la pile avec
  `docker compose up -d --build`.
- Les replica sets `shard1ReplSet` et `shard2ReplSet` ont chacun trois
  membres visibles.
- Les fixtures contenues sur chaque membre du shard1 totalisent
  16 tâches, et celles du shard2 totalisent 32 tâches. Chaque paire de
  membres secondaires/principaux contient les mêmes données.
- Les métadonnées mongos confirment que `projects` et `tasks` utilisent
  `{ company_id: "hashed" }`.
- Les 24 fixtures de projets sont réparties entre les deux shards:
  8 projets sur shard1 et 16 sur shard2.
- L'arrêt du primary de `shard1ReplSet` a provoqué l'élection automatique
  d'un autre membre; `shard1a` a été élu lors de la validation finale.
- L'API est restée disponible après l'élection, puis le nœud arrêté a été
  redémarré automatiquement dans son replica set.
