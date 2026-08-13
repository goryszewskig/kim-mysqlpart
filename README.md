# kim-mysqlpart — dbt-managed MySQL 8.0 partition maintenance

dbt project that manages **MySQL 8.0 `RANGE COLUMNS` partitions** as part of the
models themselves:

- `monthpart` — monthly partitions on `created_month` (`pYYYYMM`)
- `daypart` — daily partitions on `created_day` (`pYYYYMMDD`)

Partition maintenance (create scheme, add future partitions, drop expired ones)
is implemented once in a macro and wired into each model via `post-hook`.
All maintenance DDL is idempotent and driven by `information_schema.partitions`.

## Layout

```
docker-compose.yml          MySQL 8.0 + dbt runner (e2e entrypoint)
Dockerfile                  python:3.11 + dbt-core 1.7 + dbt-mysql 1.7
scripts/e2e.sh              end-to-end test (runs inside the dbt container)
dbt/
  dbt_project.yml           partition window config (vars.partition)
  profiles.yml              mysql profile (env-var driven)
  macros/maintain_partitions.sql
      maintain_partitions()     core: idempotent RANGE COLUMNS maintenance
      maintain_partitions_for() run-operation wrapper for live tables
  models/monthpart.sql      table + post_hook(maintain_partitions ... 'month')
  models/daypart.sql        table + post_hook(maintain_partitions ... 'day')
  models/schema.yml         not_null / unique tests
  tests/                    singular tests asserting partition invariants
```

## Configuration

Defaults live in `dbt/dbt_project.yml`:

```yaml
vars:
  partition:
    month:
      ahead: 3        # partitions guaranteed this many months into the future
      retention: 6    # partitions older than 6 months are dropped (data loss!)
    day:
      ahead: 7
      retention: 14
```

Resolution order: explicit macro argument > `var('partition')` > built-in
default. Override per invocation without touching files:

```bash
dbt run --vars '{"partition": {"day": {"ahead": 14, "retention": 30}}}'
```

## Usage

### Full end-to-end test (Docker Desktop)

```bash
docker compose up --build --abort-on-container-exit --exit-code-from dbt
docker compose down -v
```

The e2e script (`scripts/e2e.sh`) proves, in order:

1. `dbt debug` — connection OK
2. `dbt run` — models built; post-hook creates 22 daily + 10 monthly partitions
3. `dbt test` — 12 tests (not_null/unique + partition invariants) pass
4. partition layout verified against `information_schema.partitions`
5. **reconfiguration on live tables** via `run-operation`:
   month `ahead` 3→6 adds `p202612, p202701, p202702`;
   day `ahead` 7→14 adds 7 partitions, `retention` 14→7 drops the 7 oldest —
   counts and oldest boundary asserted
6. **idempotency** — same maintenance again changes nothing
7. `dbt test` — still green; exits non-zero on any failure

### Interactive

```bash
docker compose up -d mysql
docker compose run --rm --entrypoint bash dbt

# inside the container:
dbt run
dbt test
dbt run-operation maintain_partitions_for \
  --args '{"table": "daypart", "column": "created_day", "period": "day"}' \
  --vars '{"partition": {"day": {"ahead": 14, "retention": 7}}}'
```

## How the macro works

`maintain_partitions(relation, column, period, ahead, retention)`:

1. Computes the desired boundary window `[today - retention, today + ahead]`
   (monthly: 1st-of-month boundaries; daily: day boundaries).
2. Reads current partitions from `information_schema.partitions`.
3. If the table is not partitioned: one
   `ALTER TABLE ... PARTITION BY RANGE COLUMNS(col) (...)` with the full window.
4. Otherwise: `ADD PARTITION` for missing future boundaries,
   `DROP PARTITION` for boundaries older than the retention horizon.
5. Logs every action; no-ops when up to date.

Notes / conventions:

- Partition `p202609` holds rows with `column < '2026-09-01'`, i.e. August 2026
  data in a monthly scheme (boundary-based naming).
- Guarded by `{% if execute %}` — dbt renders hooks during the parse phase
  where `run_query` cannot run (this is the classic
  `'None' has no attribute 'table'` error).
- MySQL requires any unique/PK to include the partition column — the demo
  tables are CTAS-built without keys, so nothing special is needed.
- Keep loaded data within `[today - retention, today + ahead]`; MySQL rejects
  rows that fall outside all partitions (error 1526). The demo data generators
  stay inside the default window.

## Design notes / alternatives considered

- **post-hook maintenance (chosen):** partition management is versioned with
  the model, runs automatically on `dbt run`, and stays configurable via vars.
  `run-operation maintain_partitions_for` covers maintenance without rebuilds
  (e.g. a daily scheduled job).
- **Custom materialization:** cleaner for production (partition clause becomes
  part of `CREATE TABLE`), but much more code on the experimental `dbt-mysql`
  adapter for the same outcome.
- **MySQL event scheduler / stored procedure:** works without dbt, but splits
  table definitions away from dbt and is invisible to `dbt test`.
- **Catch-all `MAXVALUE` partition + `REORGANIZE`:** protects against rows
  beyond the last boundary at the cost of more complex maintenance DDL; not
  needed while `ahead` is kept positive.

Adapter: [`dbt-mysql`](https://github.com/dbeatty10/dbt-mysql) 1.7.0 on
`dbt-core` 1.7 (community adapter — MySQL has no official dbt support).
