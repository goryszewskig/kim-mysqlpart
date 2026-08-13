-- Demo fact table with MONTHLY RANGE COLUMNS partitions on `created_month`.
-- Partition maintenance runs automatically after every build via post-hook
-- (configurable through var('partition').month, see dbt_project.yml).
--
-- Demo data is generated relative to curdate() so the project works on any
-- date; rows span the last ~5 months, i.e. inside the 6-month retention.
{{
    config(
        materialized='table',
        post_hook="{{ maintain_partitions(this, 'created_month', 'month') }}"
    )
}}

select
    seq.n as id,
    cast(date_format(curdate() - interval seq.n day, '%Y-%m-01') as date) as created_month,
    round(rand() * 1000, 2) as amount
from (
    select (row_number() over (order by table_schema, table_name)) - 1 as n
    from information_schema.tables
    limit 150
) as seq
