# Session Review Log

## 2026-12-27 — PHASE-03/326, круг 3: закрытая тренировка и маска доз

9 файлов: 1 new, 8 mod.

- `app/tools.py` — **mod**: `etch_workout_status` сначала читает план; поверх `done` не пишет ничего, повтор `done` с теми же подходами возвращает план.
- `app/text.py` — **mod**: «миллиграм», «грам», «5 тыс.ед», «кап.», «М.Е.», «I.U.», «мгр» снова дозы; литры — разрешённая единица кнопки.
- `app/views.py` — **mod**: код ограничения `complaint_unknown`.
- `tests/test_dose_parity.py` — **new**: всё, что ловит `backend/app/llm/dose_guard.py`, ловится и здесь; тест читает сам модуль и его фразы.
- `tests/test_text.py`, `tests/test_tools.py`, `tests/test_oauth.py` — **mod**: образцы, состояния закрытой тренировки, `WINDOW_S > LOGIN_TTL_S`.
- `README.md`, `SESSION_REVIEW.md` — **mod**.

## 2026-12-27 — PHASE-03/326, круг 2: правки после ревью

28 файлов: 5 new, 23 mod. Смотреть первыми `app/text.py`, `app/auth_routes.py` и `app/body.py`.

- `app/text.py` — **mod**: время линейное на любом вводе; доза скрывает все числа строки; невидимые символы убираются до проверки; единицы кнопок — списком разрешённых.
- `app/auth_routes.py` — **new**: маршруты поверх SDK вынесены из `app/main.py`; пределы на `/register` и `/authorize`, `invalid_target` на `/token`.
- `app/body.py` — **new**: 10 секунд на тело запроса, обрыв клиента без traceback.
- `app/store.py`, `app/oauth.py` — **mod**: цепочка токенов живёт до 90 дней; вытесняются только неподтверждённые клиенты и их запросы; отменённая отметка остаётся с пометкой `undone`; имя клиента обрезается до очистки.
- `app/password.py` — **mod**: пароль длиннее 1024 знаков не проверяется: его нормализация тоже росла квадратично.
- `app/tools.py`, `app/backend.py`, `app/views.py` — **mod**: закрытая тренировка не перезаписывается; 422 своими словами, `detail` backend не показывается нигде; `code` и `unit_label` чистятся; `etch_mark_habit` помечен `destructiveHint`.
- `app/login.py`, `app/main.py`, `app/__main__.py`, `app/throttle.py` — **mod**: страница называет чужой аккаунт, комментарий про `SameSite=Strict`, порядок middleware, до 500 соединений.
- `tests/test_body.py`, `tests/test_entry.py`, `tests/test_journal.py` — **new**; `tests/test_oauth.py`, `test_login.py`, `test_tools.py`, `test_text.py`, `test_throttle.py`, `test_password.py`, `flow.py`, `payloads.py` — **mod**.
- `../../docker-compose.yml`, `../../../deploy/docker-compose.prod.yml` — **mod**: сеть `mcp` без postgres; пределы памяти, процессов и журнала контейнера.
- `README.md` — **mod**.

Не проверено: сборка образа, слияние compose настоящим docker, настоящий backend, claude.ai и Caddy. Гонка заметки в `etch_mark_plan_item` осталась: ей нужна ручка backend, отдельный тикет.

## 2026-12-27 — PHASE-03/326 MCP-сервис с входом по паролю и доступом из интернета

Новый сервис: 13 инструментов поверх backend, OAuth 2.1 на SDK `mcp` 2.4.1, вход по паролю владельца. Удаления нет по решению владельца, есть отмена последней своей отметки.

- `app/config.py` — **new**: настройки `MCP_*`; пустой или негодный хэш, ключ или адрес останавливают старт с именем переменной.
- `app/password.py` — **new**: scrypt-хэш без `$` (compose подставляет `$` в `.env`) и команда `python -m app.password`.
- `app/throttle.py` — **new**: пределы попыток на адрес и в целом, IPv6 считается по /64.
- `app/store.py` — **new**: SQLite с sha256 вместо токенов; повтор кода или refresh гасит цепочку; смена пароля гасит всё.
- `app/oauth.py` — **new**: провайдер для SDK: список адресов возврата, только публичные клиенты, один scope и один адрес ресурса.
- `app/login.py` — **new**: страница `/login`: CSRF, проверка `Origin`, запрет фрейма, пароль на каждое подключение.
- `app/text.py` — **new**: дозы и невидимые символы не выходят внутри обычного текста.
- `app/views.py` — **new**: явный список полей каждого ответа. Смотреть первым.
- `app/backend.py`, `app/tools.py`, `app/journal.py` — **new**: клиент backend без пересылки `detail`, инструменты, журнал записи.
- `etch_workout_status` закрывает тренировку только со сделанными подходами: сначала `PUT …/progress`, потом `done`.
- `app/main.py`, `app/__main__.py` — **new**: сборка приложения, проверка `Host`, предел тела запроса, один процесс uvicorn.
- `tests/*` — **new**: поддельный backend с полными ответами, OAuth, вход, контракт каждого инструмента.
- `Dockerfile`, `.dockerignore`, `pyproject.toml`, `uv.lock`, `README.md` — **new**.
- `../../docker-compose.yml`, `../../../deploy/docker-compose.prod.yml` — **mod**: сервис `mcp` за профилем `mcp`.
- `../../../deploy/Caddyfile.etch-mcp` — **new**: блок для Caddy на сервере.

Не проверено: сборка образа, настоящий backend, claude.ai и Caddy.
