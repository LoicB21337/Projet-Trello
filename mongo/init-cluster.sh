#!/bin/bash
set -euo pipefail

wait_for_ping() {
  local uri="$1"
  local name="$2"
  local deadline=$((SECONDS + 180))
  until mongosh "$uri" --quiet --eval "db.adminCommand({ ping: 1 }).ok" >/dev/null 2>&1; do
    if (( SECONDS >= deadline)); then
      echo "Timed out waiting for $name" >&2
      exit 1
    fi
    sleep 2
  done
}

echo "Waiting for config servers..."
wait_for_ping "mongodb://config1:27019" "config1"
wait_for_ping "mongodb://config2:27019" "config2"
wait_for_ping "mongodb://config3:27019" "config3"

mongosh "mongodb://config1:27019" --quiet <<'JS'
try {
  const status = db.adminCommand({ replSetGetStatus: 1 });
  if (status.ok === 1) {
    print("config replica set already initialized");
  } else {
    throw new Error("not initialized");
  }
} catch (_) {
  const result = db.adminCommand({
    replSetInitiate: {
      _id: "configReplSet",
      configsvr: true,
      members: [
        { _id: 0, host: "config1:27019" },
        { _id: 1, host: "config2:27019" },
        { _id: 2, host: "config3:27019" }
      ]
    }
  });
  if (!result.ok) throw new Error(tojson(result));
  print("config replica set initiated");
}
JS

echo "Waiting for config replica set primary..."
deadline=$((SECONDS + 180))
while true; do
  if mongosh "mongodb://config1:27019" --quiet --eval "print(db.hello().isWritablePrimary)" 2>/dev/null | grep -q true; then
    break
  fi
  if (( SECONDS >= deadline)); then
    echo "Timed out waiting for config replica set primary" >&2
    exit 1
  fi
  sleep 2
done

echo "Waiting for shard nodes..."
wait_for_ping "mongodb://shard1a:27018" "shard1a"
wait_for_ping "mongodb://shard1b:27018" "shard1b"
wait_for_ping "mongodb://shard2a:27018" "shard2a"
wait_for_ping "mongodb://shard2b:27018" "shard2b"
wait_for_ping "mongodb://shard1c:27018" "shard1c"
wait_for_ping "mongodb://shard2c:27018" "shard2c"

mongosh "mongodb://shard1a:27018" --quiet <<'JS'
try {
  const status = db.adminCommand({ replSetGetStatus: 1 });
  if (status.ok !== 1) throw new Error("not initialized");
  print("shard1 replica set already initialized");
} catch (_) {
  const result = db.adminCommand({
    replSetInitiate: {
      _id: "shard1ReplSet",
      members: [
        { _id: 0, host: "shard1a:27018" },
        { _id: 1, host: "shard1b:27018" },
        { _id: 2, host: "shard1c:27018" }
      ]
    }
  });
  if (!result.ok) throw new Error(tojson(result));
  print("shard1 replica set initiated");
}
JS

mongosh "mongodb://shard2a:27018" --quiet <<'JS'
try {
  const status = db.adminCommand({ replSetGetStatus: 1 });
  if (status.ok !== 1) throw new Error("not initialized");
  print("shard2 replica set already initialized");
} catch (_) {
  const result = db.adminCommand({
    replSetInitiate: {
      _id: "shard2ReplSet",
      members: [
        { _id: 0, host: "shard2a:27018" },
        { _id: 1, host: "shard2b:27018" },
        { _id: 2, host: "shard2c:27018" }
      ]
    }
  });
  if (!result.ok) throw new Error(tojson(result));
  print("shard2 replica set initiated");
}
JS

echo "Waiting for shard replica set primaries..."
for endpoint in "mongodb://shard1a:27018" "mongodb://shard2a:27018"; do
  deadline=$((SECONDS + 180))
  while true; do
    if mongosh "$endpoint" --quiet --eval "print(db.hello().isWritablePrimary)" 2>/dev/null | grep -q true; then
      break
    fi
    if (( SECONDS >= deadline)); then
      echo "Timed out waiting for shard primary at $endpoint" >&2
      exit 1
    fi
    sleep 2
  done
done

echo "Waiting for mongos..."
wait_for_ping "mongodb://mongos:27017" "mongos"

mongosh "mongodb://mongos:27017" --quiet <<'JS'
const admin = db.getSiblingDB("admin");

for (const shardName of ["shard1ReplSet", "shard2ReplSet"]) {
  const host = shardName === "shard1ReplSet"
    ? "shard1ReplSet/shard1a:27018,shard1b:27018,shard1c:27018"
    : "shard2ReplSet/shard2a:27018,shard2b:27018,shard2c:27018";
  const shards = admin.runCommand({ listShards: 1 });
  if (!shards.shards.some((shard) => shard._id === shardName)) {
    const result = admin.runCommand({ addShard: host, name: shardName });
    if (!result.ok) throw new Error(`Could not add ${shardName}: ${tojson(result)}`);
    print(`Added ${shardName}`);
  } else {
    print(`${shardName} already registered`);
  }
}

const enable = admin.runCommand({ enableSharding: "trello" });
if (!enable.ok) throw new Error(`Could not enable sharding: ${tojson(enable)}`);

function shardCollection(name, key) {
  const metadata = db.getSiblingDB("config").collections.findOne({ _id: `trello.${name}` });
  if (!metadata) {
    const result = admin.runCommand({ shardCollection: `trello.${name}`, key });
    if (!result.ok) throw new Error(`Could not shard trello.${name}: ${tojson(result)}`);
    print(`Sharded trello.${name}`);
  } else {
    print(`trello.${name} already sharded`);
  }
}

shardCollection("projects", { company_id: "hashed" });
shardCollection("tasks", { company_id: "hashed" });

const database = db.getSiblingDB("trello");
database.users.createIndex({ email: 1 }, { unique: true });
database.companies.createIndex({ invite_code: 1 }, { unique: true });
database.projects.createIndex({ company_id: 1, member_ids: 1, created_at: 1 });
database.tasks.createIndex({ company_id: 1, project_id: 1, created_at: 1 });

const now = new Date();
const companies = [];
const users = [];
const projects = [];
const tasks = [];

for (let i = 1; i <= 24; i++) {
  const suffix = i.toString(16).padStart(24, "0");
  const companyId = ObjectId(suffix);
  const inviteCode = `fixture-${i.toString().padStart(2, "0")}`;
  const ownerId = ObjectId((1000 + i).toString(16).padStart(24, "0"));
  const memberId = ObjectId((2000 + i).toString(16).padStart(24, "0"));
  const projectId = ObjectId((3000 + i).toString(16).padStart(24, "0"));

  companies.push({
    _id: companyId,
    name: `Fixture Enterprise ${i}`,
    invite_code: inviteCode,
    owner_id: ownerId,
    created_at: now
  });
  users.push({
    _id: ownerId,
    company_id: companyId,
    email: `owner${i}@fixture.example`,
    password_hash: "",
    display_name: `Owner ${i}`,
    role: "owner",
    created_at: now
  });
  users.push({
    _id: memberId,
    company_id: companyId,
    email: `member${i}@fixture.example`,
    password_hash: "",
    display_name: `Member ${i}`,
    role: "member",
    created_at: now
  });
  projects.push({
    _id: projectId,
    company_id: companyId,
    name: `Project ${i}`,
    description: "Automated sharding fixture",
    member_ids: [ownerId, memberId],
    created_by: ownerId,
    created_at: now,
    updated_at: now
  });

  for (let j = 1; j <= 2; j++) {
    tasks.push({
      _id: ObjectId((4000 + i * 10 + j).toString(16).padStart(24, "0")),
      company_id: companyId,
      project_id: projectId,
      title: `Fixture task ${i}.${j}`,
      description: "Distributed data verification fixture",
      status: j === 1 ? "todo" : "in_progress",
      assignee_ids: [memberId],
      assignee_id: memberId,
      checklist: [],
      blocked_by_ids: [],
      due_at: null,
      created_by: ownerId,
      created_at: now,
      updated_at: now
    });
  }
}

const upsertFixedDocuments = (collection, documents, key) => {
  let inserted = 0;
  for (const document of documents) {
    const query = key === "_id" ? { _id: document._id } : { [key]: document[key] };
    if (key === "email" || key === "invite_code") query[key] = document[key];
    const result = collection.updateOne(query, { $setOnInsert: document }, { upsert: true });
    if (result.upsertedCount) inserted++;
  }
  return inserted;
};

print(`Fixture companies inserted: ${upsertFixedDocuments(database.companies, companies, "_id")}`);
print(`Fixture users inserted: ${upsertFixedDocuments(database.users, users, "email")}`);
print(`Fixture projects inserted: ${upsertFixedDocuments(database.projects, projects, "_id")}`);
print(`Fixture tasks inserted: ${upsertFixedDocuments(database.tasks, tasks, "_id")}`);

print("Cluster initialization completed");
JS
