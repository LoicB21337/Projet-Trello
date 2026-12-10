#!/bin/bash
set -euo pipefail

fail() {
  echo "FAIL: $1" >&2
  exit 1
}

echo "== Cluster health =="
docker compose ps

echo "== API health =="
curl --fail --silent --show-error http://127.0.0.1:8000/api/health >/dev/null \
  || fail "API is not reachable through mongos"

echo "== Replica set membership =="
for uri in "mongodb://shard1a:27018/?directConnection=true" "mongodb://shard2a:27018/?directConnection=true"; do
  docker compose exec -T mongos mongosh "$uri" --quiet --eval '
    const status = db.adminCommand({ replSetGetStatus: 1 });
    if (status.ok !== 1) quit(1);
    if (status.members.length < 3) quit(2);
    print(status.set + ": " + status.members.length + " members");
  ' || fail "Replica set membership is incomplete"
done

echo "== Fixture data copies =="
for pair in "shard1a shard1b shard1c shard1ReplSet" "shard2a shard2b shard2c shard2ReplSet"; do
  set -- $pair
  for node in "$1" "$2" "$3"; do
    count=$(    docker compose exec -T "$node" mongosh --host 127.0.0.1 --port 27018 --quiet --eval '
      db.getMongo().setReadPref("primaryPreferred");
      print(db.getSiblingDB("trello").tasks.countDocuments({}));
    ' | tr -d '[:space:]')
    [[ "$count" =~ ^[0-9]+$ ]] || fail "Cannot read fixture data from $node"
    echo "$node: $count task documents"
  done
done

echo "== Sharding status =="
sharding_status=$(docker compose exec -T mongos mongosh "mongodb://mongos:27017" --quiet --eval '
  print(EJSON.stringify(db.getSiblingDB("config").collections.find({ _id: { $in: ["trello.projects", "trello.tasks"] } }).toArray()));
')
echo "$sharding_status"
if [[ "$sharding_status" != *"trello.projects"* || "$sharding_status" != *"trello.tasks"* ]]; then
  fail "Projects/tasks are not sharded"
fi

shard1_projects=$(docker compose exec -T shard1a mongosh --host 127.0.0.1 --port 27018 --quiet --eval 'print(db.getSiblingDB("trello").projects.countDocuments({}))' | tr -d '[:space:]')
shard2_projects=$(docker compose exec -T shard2a mongosh --host 127.0.0.1 --port 27018 --quiet --eval 'print(db.getSiblingDB("trello").projects.countDocuments({}))' | tr -d '[:space:]')
echo "Projects by shard: shard1=$shard1_projects shard2=$shard2_projects"
if [[ "$shard1_projects" -eq 0 || "$shard2_projects" -eq 0 ]]; then
  fail "Fixture projects are not represented on both shards"
fi

echo "== Automatic primary failover =="
primary=""
for node in shard1a shard1b shard1c; do
  is_primary=$(docker compose exec -T "$node" mongosh --host 127.0.0.1 --port 27018 --quiet --eval 'print(db.hello().isWritablePrimary)' | tr -d '[:space:]')
  if [[ "$is_primary" == "true" ]]; then
    primary="$node"
    break
  fi
done
[[ -n "$primary" ]] || fail "Could not identify shard1 primary"

secondary=""
for node in shard1a shard1b shard1c; do
  if [[ "$node" != "$primary" ]]; then
    secondary="$node"
    break
  fi
done

echo "Stopping $primary in shard1ReplSet"
docker compose stop "$primary"
deadline=$((SECONDS + 90))
while (( SECONDS < deadline)); do
  elected=$(docker compose exec -T "$secondary" mongosh --host 127.0.0.1 --port 27018 --quiet --eval 'print(db.hello().isWritablePrimary)' | tr -d '[:space:]' || true)
  if [[ "$elected" == "true" ]]; then
    echo "$secondary elected primary"
    break
  fi
  sleep 2
done
[[ "$elected" == "true" ]] || fail "No primary elected in shard1ReplSet"

curl --fail --silent --show-error http://127.0.0.1:8000/api/health >/dev/null \
  || fail "API is unavailable after shard1 primary failure"

docker compose start "$primary"
echo "PASS: automatic failover and API recovery"
