-- Demo fact table with DAILY RANGE COLUMNS partitions on `created_day`.
-- Partition maintenance runs automatically after every build via post-hook
-- (configurable through var('partition').day, see dbt_project.yml).
--
-- Demo data covers the last 7 days so it stays inside even a reduced
-- retention window (e.g. retention=7 as exercised by the e2e test).
{{
    config(
        materialized='table',
        post_hook="{{ maintain_partitions(this, 'created_day', 'day') }}"
    )
}}

select
    seq.n as id,
    cast(curdate() - interval seq.n day as date) as created_day,
    round(rand() * 1000, 2) as amount
from (
    select (row_number() over (order by table_schema, table_name)) - 1 as n
    from information_schema.tables
    limit 7
) as seq
