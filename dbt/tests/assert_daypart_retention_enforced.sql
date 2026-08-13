-- fails if any daily partition survived past the configured retention
{% set retention = var('partition', {}).get('day', {}).get('retention', 14) %}

select concat('expired daily partition still present: ', partition_name) as failure
from information_schema.partitions
where table_schema = '{{ target.schema }}'
  and table_name = 'daypart'
  and partition_name is not null
  and replace(partition_description, '''', '') <
      date_format(date_add(curdate(), interval -{{ retention }} day), '%Y-%m-%d')
