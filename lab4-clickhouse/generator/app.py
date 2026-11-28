"""Write three applications' JSON logs for one 5½-minute incident."""
import json
import random
import time
from datetime import datetime, timezone
from pathlib import Path

rng = random.Random(42)


def emit(stream, ts, project, app, level, message, detail_bytes):
    # Diagnostic detail is part of the message developers can inspect.
    detail = rng.randbytes(detail_bytes).hex()
    event = dict(ts=ts, project=project, app=app, level=level,
                 message=f"{message} detail={detail}")
    stream.write(json.dumps(event, separators=(",", ":")) + "\n")


def main():
    start = time.monotonic()
    with Path("/logs/events.jsonl").open("a", encoding="utf-8") as stream:
        for second in range(330):
            incident = 90 <= second < 240
            ts = datetime.now(timezone.utc).strftime("%Y-%m-%d %H:%M:%S")
            for _ in range(40):
                emit(stream, ts, "edge", "gateway", "INFO", "Request completed", 480)
            for i in range(28 if incident else 6):
                if incident and i == 0:
                    emit(stream, ts, "payments", "billing", "ERROR", "Out of memory in invoice worker", 96)
                elif incident:
                    emit(stream, ts, "payments", "billing", "DEBUG", "Invoice allocation trace", 640)
                else:
                    emit(stream, ts, "payments", "billing", "INFO", "Invoice issued", 32)
            emit(stream, ts, "security", "audit", "INFO", "Access granted", 64)
            stream.flush()
            time.sleep(max(0, start + second + 1 - time.monotonic()))


if __name__ == "__main__":
    main()
