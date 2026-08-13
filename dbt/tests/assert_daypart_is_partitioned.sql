-- fails if daypart has no partitions at all
select 'daypart is not partitioned' as failure
where not exists (
    select 1
    from information_schema.partitions
    where table_schema = '{{ target.schema }}'
      and table_name = 'daypart'
      and partition_name is not null
)
