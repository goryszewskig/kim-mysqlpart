-- fails if monthpart has no partitions at all
select 'monthpart is not partitioned' as failure
where not exists (
    select 1
    from information_schema.partitions
    where table_schema = '{{ target.schema }}'
      and table_name = 'monthpart'
      and partition_name is not null
)
