FROM python:3.11-slim

ENV PYTHONUNBUFFERED=1

# mysql client is used by the e2e script to verify partition state;
# git is required by `dbt debug`
RUN apt-get update \
 && apt-get install -y --no-install-recommends default-mysql-client git \
 && rm -rf /var/lib/apt/lists/*

RUN pip install --no-cache-dir \
    "dbt-core~=1.7.0" \
    "dbt-mysql==1.7.0" \
    "mysql-connector-python~=8.4.0"

WORKDIR /dbt
