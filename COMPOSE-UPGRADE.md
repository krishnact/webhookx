# Upgrading the WebhookX Compose examples

These examples use WebhookX 1.2.0, PostgreSQL 19.0 and Redis 8.12.2. Use Docker Compose v2. The examples use trust authentication and publish ports. Keep them on an isolated test host.

**Existing installations must migrate before running the new stack.** The new volume names intentionally start empty. Starting against empty storage can make existing configuration and pending jobs appear lost. Never mount a PostgreSQL 13 data directory into 19 or let Redis 8 rewrite the only copy of a Redis 6.2 dataset.

## Select one stack

Use a POSIX shell from the checkout. Keep the original Compose project name and working directory throughout. Run the layouts separately because they share ports and a container name.

~~~sh
file=docker-compose.yml
db=webhookx-database
# For clustering use both assignments below instead
# file=docker-compose-clustering.yml
# db=postgres
dc() { docker compose -f "$file" "$@"; }
~~~

For a fresh installation skip to Start and verify. For upgrades rehearse on a disposable copy first.

## Before switching revisions

1. Stop producers and configuration changes. Let workers finish all queued, in-flight and scheduled deliveries, including delayed retries. Check queue metrics and compare event and attempt IDs. If anything is outstanding, stop the upgrade. This procedure starts Redis empty, resets rate counters and requires no intermediate Redis version. It does not migrate persisted Redis state.
2. Save the old checkout revision, effective configuration, project name and volume IDs securely. Record endpoint, event and attempt counts plus sample IDs. Stop application services while leaving both databases running. Use the matching command below.

~~~sh
# Standalone
dc stop webhookx
# Cluster instead
# dc stop webhookx-cp webhookx-dp-gateway webhookx-dp-worker
~~~

3. Back up the default single-role database. Use a new protected backup directory outside the repository. Stop on any command error. Custom roles or extensions need separate migration planning.

~~~sh
set -eu
umask 077
backup=$(mktemp -d "$HOME/webhookx-backup.XXXXXX")
echo "$backup"
dc config > "$backup/old-compose.yml"
docker inspect --format '{{json .Mounts}}' "$(dc ps -q "$db")" "$(dc ps -q redis)" > "$backup/mounts.json"
dc exec -T "$db" pg_dump -U webhookx -d webhookx -Fc > "$backup/webhookx.dump"
dc exec -T "$db" pg_restore -l < "$backup/webhookx.dump" > "$backup/contents.txt"
dc exec -T redis redis-cli SAVE
dc stop redis "$db"
dc cp redis:/data "$backup/redis-data"
~~~

Verify the backup contains the Redis snapshot and AOF. Preserve original volumes and take offline storage snapshots including the anonymous cluster volumes. Do not use down -v or prune. Switch to the upgraded files in the same project.

## Restore existing data only

Check that the target named volumes are new and empty. PostgreSQL 19 mounts /var/lib/postgresql with a versioned data directory. The cluster uses separate cluster_ prefixed volumes. Keep ingress closed.

~~~sh
dc config -q
dc pull
dc up -d --wait "$db" redis
dc exec -T "$db" psql -U webhookx -d webhookx -c 'SHOW data_directory;'
dc exec -T "$db" pg_restore --exit-on-error --single-transaction --no-owner -U webhookx -d webhookx < "$backup/webhookx.dump"
dc exec -T "$db" vacuumdb -U webhookx -d webhookx --analyze
~~~

## Start and verify

~~~sh
dc config -q
dc pull
dc up -d
dc ps -a
dc logs webhookx-migration
dc exec -T redis redis-cli ping
curl -fsS http://localhost:9601/
~~~

- Require healthy stores, PONG, a zero exit code from migrations and HTTP 200 from the Admin API. Retry the HTTP check during startup. Confirm historical counts and IDs against the baseline.
- In a disposable environment, configure a test endpoint and source using the README workflow. Send one unique event to a controlled receiver. Return 500 once and 200 on retry. Inspect /workspaces/default/attempts and the receiver log for exactly one failure and one success for that event and endpoint. Verify a configured rate limit and recovery after its window.
- On disposable data, stop the application, recreate the two stores with dc up -d --force-recreate --wait "$db" redis and repeat startup. Verify endpoint and attempt history remain. Test both layouts separately. Reopen traffic only after checks pass.

## Rollback before reopening traffic

Stop the upgraded stack. Restore the old revision and project settings. Standalone uses the original postgres_data and redis_data volumes. For the old cluster, explicitly reattach the recorded anonymous volumes through a Compose override like the following. Substitute actual volume IDs and verify mounts with docker compose config before starting.

~~~yaml
services:
  postgres:
    volumes:
      - oldpg:/var/lib/postgresql/data
  redis:
    volumes:
      - oldredis:/data
volumes:
  oldpg:
    external: true
    name: REPLACE_WITH_OLD_PG_VOLUME_ID
  oldredis:
    external: true
    name: REPLACE_WITH_OLD_REDIS_VOLUME_ID
~~~

For clustering run docker compose -f docker-compose-clustering.yml -f rollback.yml up -d with the override. For standalone run dc up -d with the original file. Verify data and delivery before resuming producers. If new writes have occurred, pause and reconcile event IDs, jobs and database changes first to avoid missing or repeating deliveries. Never point older binaries at the new data files.
