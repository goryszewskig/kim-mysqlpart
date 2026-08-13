-- fails if the newest daily boundary is not at least tomorrow,
-- i.e. there is no partition ready to receive tomorrow's data
select 'daypart has no partition covering tomorrow' as failure
from information_schema.partitions
where table_schema = '{{ target.schema }}'
  and table_name = 'daypart'
  and partition_name is not null
having max(replace(partition_description, '''', '')) <
       date_format(date_add(curdate(), interval 1 day), '%Y-%m-%d')
