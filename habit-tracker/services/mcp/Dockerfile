# [review:need-review] PHASE-03/326
# summary: image of the MCP service — locked dependencies through uv, an unprivileged user, the database directory as the only writable place, a health check that asks under the public name
FROM python:3.12-slim

COPY --from=ghcr.io/astral-sh/uv:0.9 /uv /uvx /bin/

WORKDIR /app

ENV UV_PROJECT_ENVIRONMENT=/opt/venv \
    UV_COMPILE_BYTECODE=1 \
    UV_LINK_MODE=copy \
    PYTHONDONTWRITEBYTECODE=1 \
    PYTHONUNBUFFERED=1

# Locked dependencies first (layer cache friendly)
COPY pyproject.toml uv.lock ./
RUN uv sync --frozen --no-dev

COPY app ./app

# The one container the internet reaches runs as nobody in particular. A named
# volume mounted at /data takes the owner of this directory on its first start.
RUN groupadd --system --gid 10001 etch \
    && useradd --system --uid 10001 --gid etch --no-create-home etch \
    && install -d -o etch -g etch -m 0700 /data
USER etch

ENV PATH="/opt/venv/bin:$PATH" \
    MCP_HOST=0.0.0.0 \
    MCP_PORT=8826 \
    MCP_DB_PATH=/data/mcp.db

EXPOSE 8826

# The service answers under its public name only, so the check has to use it.
HEALTHCHECK --interval=30s --timeout=5s --start-period=10s --retries=3 \
    CMD ["python", "-c", "import os, urllib.parse as p, urllib.request as r; r.urlopen(r.Request('http://127.0.0.1:' + os.environ['MCP_PORT'] + '/healthz', headers={'Host': p.urlsplit(os.environ['MCP_PUBLIC_URL']).netloc}), timeout=3)"]

CMD ["python", "-m", "app"]
