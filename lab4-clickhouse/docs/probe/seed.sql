INSERT INTO lab.logs VALUES
    (now() - INTERVAL 2 DAY, 'lab5', 'billing', 'ERROR', 'Out of memory TTL check', 23, 168);

INSERT INTO lab.metric_samples VALUES
    (tuple(toUInt64(12345), toUUID('00000000-0000-0000-0000-000000012345')), now64(3) - INTERVAL 2 DAY, 42);

-- Keep the same physical part for both read paths.
CREATE TABLE lab.s3_probe AS lab.logs
ENGINE = MergeTree
PARTITION BY toDate(ts)
ORDER BY (project, app, ts)
SETTINGS storage_policy = 'hot_cold', min_bytes_for_wide_part = 0, min_rows_for_wide_part = 0;

SYSTEM STOP MERGES lab.s3_probe;

INSERT INTO lab.s3_probe
WITH if(number % 12 = 0, 'billing', concat('app-', toString(number % 12))) AS service,
     arrayStringConcat(arrayMap(i -> hex(cityHash64(number, i)), range(9)), ' ') AS diagnostic
SELECT toDateTime({day:Date}, 'UTC') + toIntervalSecond(intDiv(number, 12)),
       'lab5', service, if(number % 997 = 0, 'ERROR', 'INFO'),
       concat(if(number % 997 = 0, 'Out of memory: ', 'Completed request: '), diagnostic),
       toUInt32(length(diagnostic)), 168
FROM numbers(600000)
SETTINGS max_threads = 1, max_insert_threads = 1;
