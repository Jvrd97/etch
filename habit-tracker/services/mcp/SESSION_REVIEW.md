# Session Review Log

## 2026-12-27 — PHASE-03/326 MCP-сервис с входом по паролю и доступом из интернета

Новый сервис: 13 инструментов поверх backend, OAuth 2.1 на SDK `mcp` 2.4.1, вход по паролю владельца. Удаления нет по решению владельца, есть отмена последней своей отметки.

- `app/config.py` — **new**: настройки `MCP_*`; пустой или негодный хэш, ключ или адрес останавливают старт с именем переменной.
- `app/password.py` — **new**: scrypt-хэш без `$` (compose подставляет `$` в `.env`) и команда `python -m app.password`.
- `app/throttle.py` — **new**: пределы попыток на адрес и в целом, IPv6 считается по /64.
- `app/store.py` — **new**: SQLite с sha256 вместо токенов; повтор кода или refresh гасит цепочку; смена пароля гасит всё.
- `app/oauth.py` — **new**: провайдер для SDK: список адресов возврата, только публичные клиенты, один scope и один адрес ресурса.
- `app/login.py` — **new**: страница `/login`: CSRF, проверка `Origin`, запрет фрейма, пароль на каждое подключение.
- `app/text.py` — **new**: дозы и невидимые символы не выходят внутри обычного текста; шаблоны повторяют `backend/app/llm/dose_guard.py`.
- `app/views.py` — **new**: явный список полей каждого ответа. Смотреть первым.
- `app/backend.py`, `app/tools.py`, `app/journal.py` — **new**: клиент backend без пересылки `detail`, инструменты, журнал записи.
- `etch_workout_status` закрывает тренировку только со сделанными подходами: сначала `PUT …/progress`, потом `done`; отказ 422 плану тренировки показывается текстом backend.
- `app/main.py`, `app/__main__.py` — **new**: сборка приложения, проверка `Host`, предел тела запроса, один процесс uvicorn.
- `tests/*` — **new**: поддельный backend с полными ответами, OAuth, вход, контракт каждого инструмента.
- `Dockerfile`, `.dockerignore`, `pyproject.toml`, `uv.lock`, `README.md` — **new**.
- `../../docker-compose.yml`, `../../../deploy/docker-compose.prod.yml` — **mod**: сервис `mcp` за профилем `mcp`.
- `../../../deploy/Caddyfile.etch-mcp` — **new**: блок для Caddy на сервере.

Не проверено: сборка образа, настоящий backend, claude.ai и Caddy.
