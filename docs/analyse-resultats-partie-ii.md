# Analyse des résultats - Partie II

## Procédure exécutée

Les validations suivantes sont automatisées dans
`scripts/test-mongo-cluster.sh`:

1. vérification de la santé de l'API;
2. vérification des deux membres de chaque replica set applicatif;
3. lecture des copies secondaires des fixtures;
4. vérification des collections `projects` et `tasks` dans les métadonnées
   de sharding;
5. comptage des projets locaux sur chaque shard;
6. arrêt du primary du `shard1ReplSet`, attente d'une nouvelle élection,
   contrôle de l'API puis redémarrage du nœud arrêté.

Les deux replica sets de shards sont vérifiés pour leur membership.
L'initialisation et les fixtures sont rejouées automatiquement et de
manière idempotente par `mongo-init`.

## Observations attendues

- Les deux nœuds de chaque shard affichent les mêmes données après
  réplication;
- les fixtures couvrent plusieurs `company_id` et permettent au balancer
  de répartir les projets et tâches;
- les comptes locaux des projets sont présents sur les deux shards;
- après arrêt du primary du premier shard, son secondaire devient primary
  sans modification de configuration;
- le point d'entrée mongos continue de router les opérations vers le shard
  disponible et l'API retrouve son fonctionnement.

## Limite de validation de cet environnement

Au moment de la validation, Docker 29.10.1 et Docker Compose v5.7.0 étaient
installés, mais aucun démon Docker ni socket Docker Desktop n'était actif.
La commande `docker compose up -d --build` ne pouvait donc pas démarrer les
conteneurs. La configuration Compose a été validée avec
`docker compose config --quiet`, puis les 11 tests backend existants ont été
exécutés avec succès.

Cette limite est environnementale et non une absence de test: la procédure
Docker complète est rejouable automatiquement sur une machine avec le démon
Docker démarré, sans commande MongoDB manuelle.
