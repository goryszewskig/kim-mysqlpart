{#
=============================================================================
 maintain_partitions(relation, column, period, ahead=none, retention=none)

 Idempotent MySQL 8.0 RANGE COLUMNS partition maintenance.

   relation:  target table relation (use `this` from a model hook)
   column:    partition key column (DATE or DATETIME)
   period:    'month'  -> partitions named pYYYYMM, boundary = 1st of month
              'day'    -> partitions named pYYYYMMDD, boundary = the day
   ahead:     partitions are guaranteed to exist this many periods into
              the future (missing ones are created with ADD PARTITION)
   retention: partitions with a boundary older than this many periods are
              dropped (DROP PARTITION -> data in them is deleted!)

 Resolution order for ahead/retention:
   explicit argument > var('partition')[period] > built-in default
 (built-in defaults: month ahead=3 retention=6, day ahead=7 retention=14)

 Partition pX holds rows where column < boundary X, i.e. partition
 p202609 holds August 2026 data for a monthly scheme.
=============================================================================
#}
{% macro maintain_partitions(relation, column, period, ahead=none, retention=none) %}

    {# Hooks are also rendered during the parse phase (execute == false).
       run_query would fail there, so all DB access is guarded by execute. #}
    {% if execute %}

    {% if period not in ['month', 'day'] %}
        {{ exceptions.raise_compiler_error(
            "maintain_partitions: period must be 'month' or 'day', got '" ~ period ~ "'") }}
    {% endif %}

    {% set builtin = {'month': {'ahead': 3, 'retention': 6},
                      'day':   {'ahead': 7, 'retention': 14}} %}
    {% set cfg = var('partition', {}).get(period, {}) %}
    {% set ahead = (ahead if ahead is not none else cfg.get('ahead', builtin[period]['ahead'])) | int %}
    {% set retention = (retention if retention is not none else cfg.get('retention', builtin[period]['retention'])) | int %}

    {# -- desired window of partition boundaries, oldest -> newest ---------- #}
    {% set today = modules.datetime.date.today() %}
    {% set ns = namespace(desired=[], existing=[]) %}
    {% for i in range(-retention, ahead + 1) %}
        {% if period == 'month' %}
            {% set total = today.year * 12 + today.month - 1 + i %}
            {% set name = 'p%04d%02d' % (total // 12, total % 12 + 1) %}
            {% set boundary = '%04d-%02d-01' % (total // 12, total % 12 + 1) %}
        {% else %}
            {% set d = today + modules.datetime.timedelta(days=i) %}
            {% set name = 'p' ~ d.strftime('%Y%m%d') %}
            {% set boundary = d.isoformat() %}
        {% endif %}
        {% set ns.desired = ns.desired + [{
            'name': name,
            'boundary': boundary,
            'ddl': "PARTITION " ~ name ~ " VALUES LESS THAN ('" ~ boundary ~ "')"
        }] %}
    {% endfor %}
    {% set min_desired = (ns.desired | map(attribute='boundary') | list) | min %}

    {# -- current state ----------------------------------------------------- #}
    {% set state_sql %}
        select partition_name as name,
               replace(partition_description, '''', '') as boundary
        from information_schema.partitions
        where table_schema = '{{ relation.schema }}'
          and table_name = '{{ relation.identifier }}'
          and partition_name is not null
        order by partition_ordinal_position
    {% endset %}
    {% set result = run_query(state_sql) %}
    {% if result is not none %}
        {% for row in result.rows %}
            {% set ns.existing = ns.existing + [{'name': row['name'], 'boundary': row['boundary']}] %}
        {% endfor %}
    {% endif %}

    {# -- reconcile --------------------------------------------------------- #}
    {% if ns.existing | length == 0 %}
        {{ log('[' ~ relation.identifier ~ '] not partitioned -> PARTITION BY RANGE COLUMNS('
               ~ column ~ ') with ' ~ ns.desired | length ~ ' partitions ('
               ~ min_desired ~ ' .. '
               ~ (ns.desired | map(attribute='boundary') | list) | max ~ ')', info=true) }}
        {% do run_query("ALTER TABLE " ~ relation
                        ~ " PARTITION BY RANGE COLUMNS(" ~ column ~ ") ("
                        ~ (ns.desired | map(attribute='ddl') | join(', ')) ~ ")") %}
    {% else %}
        {% set max_existing = (ns.existing | map(attribute='boundary') | list) | max %}
        {% set to_add = ns.desired | selectattr('boundary', 'greaterthan', max_existing) | list %}
        {% if to_add | length > 0 %}
            {{ log('[' ~ relation.identifier ~ '] adding ' ~ to_add | length ~ ' partition(s): '
                   ~ (to_add | map(attribute='name') | join(', ')), info=true) }}
            {% do run_query("ALTER TABLE " ~ relation ~ " ADD PARTITION ("
                            ~ (to_add | map(attribute='ddl') | join(', ')) ~ ")") %}
        {% endif %}
        {% set to_drop = ns.existing | selectattr('boundary', 'lessthan', min_desired) | list %}
        {% if to_drop | length > 0 %}
            {{ log('[' ~ relation.identifier ~ '] dropping ' ~ to_drop | length ~ ' expired partition(s): '
                   ~ (to_drop | map(attribute='name') | join(', ')), info=true) }}
            {% do run_query("ALTER TABLE " ~ relation ~ " DROP PARTITION "
                            ~ (to_drop | map(attribute='name') | join(', '))) %}
        {% endif %}
        {% if to_add | length == 0 and to_drop | length == 0 %}
            {{ log('[' ~ relation.identifier ~ '] partitions up to date ('
                   ~ ns.existing | length ~ ' partitions)', info=true) }}
        {% endif %}
    {% endif %}

    select 'partition maintenance ok' as status

    {% endif %}
{% endmacro %}


{#
=============================================================================
 maintain_partitions_for(table, column, period, ahead=none, retention=none)

 Standalone wrapper so maintenance can be applied to an already-built table
 without rebuilding the model:

   dbt run-operation maintain_partitions_for \
     --args '{"table": "daypart", "column": "created_day", "period": "day"}' \
     --vars '{"partition": {"day": {"ahead": 14, "retention": 7}}}'
=============================================================================
#}
{% macro maintain_partitions_for(table, column, period, ahead=none, retention=none) %}
    {% set rel = adapter.get_relation(database=none, schema=target.schema, identifier=table) %}
    {% if rel is none %}
        {{ exceptions.raise_compiler_error('Table ' ~ target.schema ~ '.' ~ table ~ ' does not exist') }}
    {% endif %}
    {% do maintain_partitions(rel, column, period, ahead, retention) %}
    {{ log('maintain_partitions_for(' ~ table ~ ') finished', info=true) }}
{% endmacro %}
