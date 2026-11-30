#!/usr/bin/env bash
set -euo pipefail

out=$(mkdir -p "$1" && cd "$1" && pwd)
ch() { docker compose exec -T clickhouse clickhouse-client "$@"; }
day=$(ch -q 'SELECT toString(today() - 2)')
sql() { ch --param_day "$day" -q "$1"; }
search=$(cat docs/probe/search.sql)
run_query() { ch --param_day "$day" --query_id "lab5-$1" -q "$search FORMAT TSVRaw"; }

ch -q 'SELECT version()' > "$out/clickhouse-version.txt"
ch --param_day "$day" --multiquery < docs/probe/seed.sql
[[ $(sql "SELECT uniqExact(table) FROM system.parts WHERE database='lab' AND table IN ('logs','metric_samples') AND active AND disk_name='s3_cache'") == 2 ]]
[[ $(sql "SELECT count() FROM lab.logs WHERE message='Out of memory TTL check'") == 1 ]]
[[ $(sql 'SELECT value FROM lab.metric_samples WHERE id.1=12345') == 42 ]]

placement="SELECT disk_name,name,rows,bytes_on_disk FROM system.parts WHERE database='lab' AND table='s3_probe' AND active ORDER BY name"
sql "$placement FORMAT TSVWithNames" > "$out/parts-before.tsv"
grep -q '^default' "$out/parts-before.tsv"
sql "EXPLAIN indexes=1 $search" > "$out/explain.txt"
for i in {1..5}; do run_query "local-$i"; done > "$out/local-results.tsv"
[[ $(cut -f1 "$out/local-results.tsv" | sort -u) == 51 ]]

sql "ALTER TABLE lab.s3_probe MOVE PARTITION ID '${day//-/}' TO VOLUME 'cold'"
sql "$placement FORMAT TSVWithNames" > "$out/parts-after.tsv"
grep -q '^s3_cache' "$out/parts-after.tsv"
diff <(cut -f2- "$out/parts-before.tsv") <(cut -f2- "$out/parts-after.tsv")
sql "SELECT remote_path, local_path, size FROM system.remote_data_paths
WHERE position(local_path,toString((SELECT uuid FROM system.tables WHERE database='lab' AND name='s3_probe')))>0
ORDER BY local_path,remote_path FORMAT TSVWithNames" > "$out/objects.tsv"
[[ $(wc -l < "$out/objects.tsv") -gt 1 ]]

source docs/capture-s3.sh
clear_cache() {
  ch --multiquery -q 'SYSTEM DROP FILESYSTEM CACHE; SYSTEM DROP MARK CACHE;'
}

clear_cache
capture cold run_query cold-1 > "$out/cold-results.tsv"
capture warm run_query warm-1 > "$out/warm-results.tsv"
for i in {2..5}; do
  clear_cache
  run_query "cold-$i" >> "$out/cold-results.tsv"
  run_query "warm-$i" >> "$out/warm-results.tsv"
done
diff "$out/local-results.tsv" "$out/cold-results.tsv"
diff "$out/local-results.tsv" "$out/warm-results.tsv"
awk -F '\t' '$3=="GET" && $5!="" {found=1} END {exit !found}' "$out/cold-http.tsv"

sql 'SYSTEM FLUSH LOGS'
ch < docs/probe/query-log.sql > "$out/queries.tsv"
awk -F '\t' '$1 ~ /^lab5-cold-/ {cold+=$5; n++} $1 ~ /^lab5-warm-/ {warm+=$5; m++}
  END {exit !(n==5 && m==5 && cold>0 && warm<cold)}' "$out/queries.tsv"

# Exercise DELETE on an actual cold part with a disposable table.
sql "CREATE TABLE lab.ttl_probe (ts DateTime) ENGINE=MergeTree ORDER BY ts
TTL ts+INTERVAL 1 DAY TO VOLUME 'cold', ts+INTERVAL 3 DAY DELETE SETTINGS storage_policy='hot_cold'"
sql "INSERT INTO lab.ttl_probe VALUES (now()-INTERVAL 2 DAY)"
[[ $(sql "SELECT disk_name FROM system.parts WHERE database='lab' AND table='ttl_probe' AND active") == s3_cache ]]
sql 'ALTER TABLE lab.ttl_probe MODIFY TTL ts - INTERVAL 1 SECOND DELETE SETTINGS materialize_ttl_after_modify=0'
sql 'ALTER TABLE lab.ttl_probe MATERIALIZE TTL SETTINGS mutations_sync=1'
[[ $(sql 'SELECT count() FROM lab.ttl_probe') == 0 ]]
printf '%s\n' 'TTL DELETE removed the row from a cold part' | tee "$out/ttl-delete.txt"
