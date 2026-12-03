CREATE DATABASE IF NOT EXISTS lab;

CREATE TABLE IF NOT EXISTS lab.logs
(
    ts DateTime('UTC'),
    project LowCardinality(String),
    app LowCardinality(String),
    level LowCardinality(String),
    message String,
    raw_bytes UInt32,
    retention_hours UInt16,
    CONSTRAINT allowed_retention CHECK retention_hours IN (24, 72, 168, 720, 4320, 8760),
    INDEX message_tokens lowerUTF8(message) TYPE text(tokenizer = splitByNonAlpha)
)
ENGINE = MergeTree
PARTITION BY (toDate(ts), retention_hours)
ORDER BY (project, app, ts)
TTL ts + INTERVAL 1 DAY TO VOLUME 'cold',
    ts + toIntervalHour(retention_hours) DELETE
SETTINGS storage_policy = 'hot_cold';

SET allow_experimental_time_series_table = 1;

CREATE TABLE IF NOT EXISTS lab.metric_samples
(
    id Tuple(UInt64, UUID),
    timestamp DateTime64(3) CODEC(DoubleDelta, ZSTD),
    value Float64 CODEC(ZSTD)
)
ENGINE = MergeTree
PARTITION BY toDate(timestamp)
ORDER BY (id, timestamp)
TTL toDateTime(timestamp) + INTERVAL 1 DAY TO VOLUME 'cold'
SETTINGS storage_policy = 'hot_cold';

CREATE TABLE IF NOT EXISTS lab.metric_tags
(
    id Tuple(UInt64, UUID) DEFAULT tuple(sipHash64(metric_name), reinterpretAsUUID(sipHash128(tags))),
    metric_name LowCardinality(String),
    tags Map(LowCardinality(String), String),
    min_time SimpleAggregateFunction(min, Nullable(DateTime64(3))),
    max_time SimpleAggregateFunction(max, Nullable(DateTime64(3)))
)
ENGINE = AggregatingMergeTree
ORDER BY (metric_name, id)
SETTINGS allow_dimensions_outside_sorting_key = 1;

CREATE TABLE IF NOT EXISTS lab.metrics ENGINE = TimeSeries
SAMPLES lab.metric_samples TAGS lab.metric_tags;

CREATE VIEW IF NOT EXISTS lab.disk_free AS
SELECT timestamp AS ts, value AS bytes
FROM lab.metric_samples
WHERE id IN
(
    SELECT id FROM lab.metric_tags
    WHERE metric_name = 'ClickHouseAsyncMetrics_DiskAvailable' AND tags['disk'] = 'default'
);

CREATE TABLE IF NOT EXISTS lab.logs_size_history
(
    ts DateTime('UTC'),
    bytes UInt64
)
ENGINE = MergeTree
ORDER BY ts;

CREATE MATERIALIZED VIEW IF NOT EXISTS lab.sample_logs_size
REFRESH EVERY 1 MINUTE APPEND TO lab.logs_size_history AS
SELECT now() AS ts, sum(bytes_on_disk) AS bytes
FROM system.parts
WHERE database = 'lab' AND table = 'logs' AND active;

CREATE USER IF NOT EXISTS grafana IDENTIFIED WITH sha256_password BY 'grafana'
SETTINGS readonly = 1, max_execution_time = 30 CHANGEABLE_IN_READONLY;
GRANT SELECT ON lab.* TO grafana;
GRANT SELECT ON system.parts TO grafana;
GRANT SELECT ON system.query_log TO grafana;
