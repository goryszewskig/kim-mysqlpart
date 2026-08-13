-- fails if the newest monthly boundary is not at least one month ahead,
-- i.e. there is no partition ready to receive next month's data
select 'monthpart has no partition covering next month' as failure
from information_schema.partitions
where table_schema = '{{ target.schema }}'
  and table_name = 'monthpart'
  and partition_name is not null
having max(replace(partition_description, '''', '')) <
       date_format(date_add(curdate(), interval 1 month), '%Y-%m-01')
