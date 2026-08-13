-- fails if any monthly partition survived past the configured retention
{% set retention = var('partition', {}).get('month', {}).get('retention', 6) %}

select concat('expired monthly partition still present: ', partition_name) as failure
from information_schema.partitions
where table_schema = '{{ target.schema }}'
  and table_name = 'monthpart'
  and partition_name is not null
  and replace(partition_description, '''', '') <
      date_format(date_add(curdate(), interval -{{ retention }} month), '%Y-%m-01')
