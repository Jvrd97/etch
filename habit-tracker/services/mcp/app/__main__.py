# [review:need-review] PHASE-03/326
# summary: `python -m app` — settings, logging without request lines, one uvicorn worker with a ceiling on connections
from __future__ import annotations

import logging

import uvicorn

from app.config import load_settings
from app.main import create_app

# Their INFO lines carry addresses with codes in the query and tool arguments.
QUIET_LOGGERS = ("mcp", "httpx2", "httpcore2")
# One owner needs a handful; the rest is room for strangers holding theirs open.
# With a body of the largest size each, this many take about 350 MB, and the limit
# of the container is 512. Beyond them uvicorn answers 503.
MAX_CONNECTIONS = 500


def main() -> None:
    settings = load_settings()
    logging.basicConfig(
        level=logging.INFO, format="%(asctime)s %(levelname)s %(name)s: %(message)s"
    )
    for name in QUIET_LOGGERS:
        logging.getLogger(name).setLevel(logging.WARNING)
    # One worker: the attempt limits live in the memory of the process.
    uvicorn.run(
        create_app(settings),
        host=settings.host,
        port=settings.port,
        access_log=False,
        server_header=False,
        limit_concurrency=MAX_CONNECTIONS,
        # The proxy's header is read by the throttle alone; uvicorn would take
        # the client's own claim for the address.
        proxy_headers=False,
    )


if __name__ == "__main__":
    main()
