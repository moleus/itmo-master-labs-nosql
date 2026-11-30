SELECT query_id, query_duration_ms, read_rows, read_bytes,
       ProfileEvents['S3GetObject'] AS get_requests,
       ProfileEvents['ReadBufferFromS3Bytes'] AS s3_bytes
FROM system.query_log
WHERE type = 'QueryFinish' AND query_id LIKE 'lab5-%'
ORDER BY query_id
FORMAT TSVWithNames
