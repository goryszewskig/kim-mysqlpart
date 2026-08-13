#!/usr/bin/env bash
# End-to-end test for the dbt + MySQL 8.0 partition management demo.
#
#   1. dbt debug                      - connectivity check
#   2. dbt run                        - build models, post-hook creates partitions
#   3. dbt test                       - generic + partition-aware singular tests
#   4. verify partition layout        - against information_schema
#   5. reconfigure window             - run-operation adds future / drops expired
#                                       partitions on the LIVE tables (no rebuild)
#   6. idempotency                    - same maintenance again changes nothing
#   7. dbt test                       - everything still green
set -euo pipefail
cd /dbt

step() { printf '\n==================================================================\n== %s\n==================================================================\n' "$*"; }
fail() { echo "E2E FAILED: $*"; exit 1; }

mysqlq() {
    mysql --skip-ssl -h "$MYSQL_HOST" -P "$MYSQL_PORT" -u "$MYSQL_USER" -p"$MYSQL_PASSWORD" \
          "$MYSQL_DATABASE" -N -B -e "$1"
}

show_partitions() {
    mysql --skip-ssl -h "$MYSQL_HOST" -P "$MYSQL_PORT" -u "$MYSQL_USER" -p"$MYSQL_PASSWORD" \
          "$MYSQL_DATABASE" -t -e "
        select table_name, partition_name, partition_description
        from information_schema.partitions
        where table_schema = '$MYSQL_DATABASE'
          and table_name in ('monthpart', 'daypart')
          and partition_name is not null
        order by table_name, partition_ordinal_position"
}

part_count() {
    mysqlq "select count(*) from information_schema.partitions
            where table_schema='$MYSQL_DATABASE' and table_name='$1'
              and partition_name is not null"
}

part_min_boundary() {
    mysqlq "select min(replace(partition_description, '''', ''))
            from information_schema.partitions
            where table_schema='$MYSQL_DATABASE' and table_name='$1'
              and partition_name is not null"
}

step "1/7 dbt debug"
dbt debug

step "2/7 dbt run - build models, post-hook partition maintenance"
dbt run

step "3/7 dbt test"
dbt test

step "4/7 verify partition layout (defaults: month ahead=3 retention=6, day ahead=7 retention=14)"
show_partitions
m1=$(part_count monthpart)
d1=$(part_count daypart)
echo "counts -> monthpart: $m1 (expect 10), daypart: $d1 (expect 22)"
[ "$m1" -eq 10 ] || fail "monthpart partition count $m1 != 10"
[ "$d1" -eq 22 ] || fail "daypart partition count $d1 != 22"

step "5/7 reconfigure on LIVE tables: month ahead 3->6, day ahead 7->14, day retention 14->7"
dbt run-operation maintain_partitions_for \
    --args '{"table": "monthpart", "column": "created_month", "period": "month"}' \
    --vars '{"partition": {"month": {"ahead": 6, "retention": 6}}}'
dbt run-operation maintain_partitions_for \
    --args '{"table": "daypart", "column": "created_day", "period": "day"}' \
    --vars '{"partition": {"day": {"ahead": 14, "retention": 7}}}'

m2=$(part_count monthpart)
d2=$(part_count daypart)
echo "counts -> monthpart: $m2 (expect 13 = 10 + 3 new), daypart: $d2 (expect 22 = +7 new -7 dropped)"
[ "$m2" -eq 13 ] || fail "monthpart partition count $m2 != 13"
[ "$d2" -eq 22 ] || fail "daypart partition count $d2 != 22"

min_day=$(part_min_boundary daypart)
exp_min_day=$(date -d "-7 days" +%F)
echo "daypart oldest boundary: $min_day (expect $exp_min_day)"
[ "$min_day" = "$exp_min_day" ] || fail "expired day partitions were not dropped"

step "6/7 idempotency - running the same maintenance again must change nothing"
dbt run-operation maintain_partitions_for \
    --args '{"table": "monthpart", "column": "created_month", "period": "month"}' \
    --vars '{"partition": {"month": {"ahead": 6, "retention": 6}}}'
dbt run-operation maintain_partitions_for \
    --args '{"table": "daypart", "column": "created_day", "period": "day"}' \
    --vars '{"partition": {"day": {"ahead": 14, "retention": 7}}}'
m3=$(part_count monthpart)
d3=$(part_count daypart)
[ "$m3" -eq "$m2" ] || fail "monthpart count changed on idempotent re-run ($m2 -> $m3)"
[ "$d3" -eq "$d2" ] || fail "daypart count changed on idempotent re-run ($d2 -> $d3)"

step "7/7 dbt test - final verification"
dbt test --vars '{"partition": {"month": {"ahead": 6, "retention": 6}, "day": {"ahead": 14, "retention": 7}}}'

step "final partition layout"
show_partitions

echo
echo "E2E PASSED"
