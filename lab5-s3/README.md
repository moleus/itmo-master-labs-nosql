# ЛР-5. Логи и метрики ClickHouse на S3

Взял стенд ЛР-4, где мы пишем логи и метрики в ClickHouse. Теперь parts по TTL переезжают в долговременное хранилище S3, чтобы экономить на хранении. В качестве S3 использовал Silo (MinIO fork).

В ClickHouse настроил два volumes, `hot` и `cold`. Для `cold` используется `s3_cache`, локальный дисковый cache поверх S3. При положительном `move_factor` ClickHouse может выгружать parts с диска до истечения TTL, если свободное место опустилось ниже порога. В стенде выставил `move_factor: 0`.

Для логов сменил размер partition с месяца на день. ClickHouse может выгрузить part, когда все строки в нём достигли TTL. С дневной partition любая строка становится доступна для переноса примерно за 24–48 часов от времени события. Фактический перенос выполняется в фоне. [Таблицы и TTL](../lab4-clickhouse/clickhouse/init.sql)

При чтении из S3 ClickHouse использует HTTP-заголовок `Range`. Silo отдаёт запрошенный диапазон байтов. Так ClickHouse может прочитать нужный диапазон строк из колонки без скачивания всего объекта.

На исходящем интерфейсе Silo выставил задержку 25 мс через `tc netem`. Выполнил один SQL на локальном диске, на S3 с холодным cache и после прогрева cache.

```sql
SELECT
    count() AS matches,
    sum(length(message)) AS message_bytes
FROM lab.s3_probe
WHERE project = 'lab5'
    AND app = 'billing'
    AND ts >= toDateTime(toDate('2026-11-28'), 'UTC')
    AND ts < toDateTime(toDate('2026-11-28'), 'UTC')
        + INTERVAL 1 DAY
    AND hasPhrase(lowerUTF8(message), 'out of memory')
SETTINGS
    use_query_cache = 0,
    enable_filesystem_cache = 1
```

![Grafana Explore, поисковый запрос и время прогонов по порядку](docs/screenshots/lab5-grafana-search.png)

![Grafana Explore, EXPLAIN indexes и размещение активных parts](docs/screenshots/lab5-grafana-explain.png)

Сдампил трафик между ClickHouse и Silo при чтении из S3. В дампе ключи объектов выглядят как случайные строки. На диаграмме заменил их именами файлов ClickHouse из `system.remote_data_paths`.

![Порядок чтения файлов ClickHouse из S3](docs/screenshots/lab5-http-timeline.png)

Дольше всего скачивался диапазон текстовой колонки `message`. ClickHouse прочитал около 9,45 MiB из объекта размером 89,45 MiB. На диаграмме видно, какие файлы ClickHouse читает первыми, где начинает чтение данных после marks и какие запросы идут параллельно.

Отдельно повторил тот же Range GET к Silo. С искусственной задержкой медиана составила 329 мс, после её отключения — 8,4 мс. Это время одного HTTP-запроса. При большем RTT TCP дольше ждёт подтверждений, прежде чем отправить следующую порцию данных.
