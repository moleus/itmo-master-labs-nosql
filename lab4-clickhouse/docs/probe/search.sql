SELECT
    count() AS matches,
    sum(length(message)) AS message_bytes
FROM lab.s3_probe
WHERE project = 'lab5'
    AND app = 'billing'
    AND ts >= toDateTime({day:Date}, 'UTC')
    AND ts < toDateTime({day:Date}, 'UTC')
        + INTERVAL 1 DAY
    AND hasPhrase(lowerUTF8(message), 'out of memory')
SETTINGS
    use_query_cache = 0,
    enable_filesystem_cache = 1
