# Etch MCP

Сервис даёт Claude 13 инструментов поверх Etch: семь читают, шесть пишут. Он единственный виден из интернета; backend остаётся внутри Tailscale. Войти может только владелец, по отдельному паролю.

## Что видно наружу

| Инструмент | Что делает |
|---|---|
| `etch_today`, `etch_day` | план дня с отметками, якоря, счёт задач, итог |
| `etch_week` | итоги недели и сравнение с прошлой |
| `etch_habits` | кнопки привычек на день и серии |
| `etch_health` | сон, показатели и тренировки за период до 31 дня |
| `etch_summary` | баллы, серии и рекорды за неделю или месяц |
| `etch_workout_get` | план тренировки, ограничения, разрешённые упражнения |
| `etch_mark_habit` | отметить привычку; ключ идемпотентности обязателен. Кнопка вида `set_value` заменяет значение дня, поэтому инструмент помечен `destructiveHint` |
| `etch_undo_mark` | отменить последнюю неотменённую отметку, сделанную отсюда |
| `etch_mark_plan_item` | поставить пункту плана `done`, `failed` или `skipped` |
| `etch_workout_propose` | попросить Etch предложить тренировку (до двух минут) |
| `etch_workout_set` | записать план тренировки целиком; закрытую тренировку не меняет |
| `etch_workout_status` | принять, закрыть или пропустить тренировку; закрыть — только со сделанными подходами, закрытую не меняет |

Удаления нет: так решил владелец.

Наружу не уходят блокнот дня, заметки, чат с AI, добавки, тексты жалоб и дозы. Держат это три правила:

- ответ собирается из полей, перечисленных в `app/views.py`; новое поле backend само наружу не попадёт;
- нашлась в строке доза — скрыты все числа строки: «Магний 2х400 мг» выходит как «Магний [доза скрыта]». Число кнопки выходит, только если её единица есть в списке безвредных: раз, минуты, километры, литры, шаги и подобные (`_SHOWN_UNIT` в `app/text.py`). Остальные единицы дают `null`, в том числе «шт» и «мл»;
- текст ошибки backend не пересылается. Отказ плану из-за жалобы выглядит как «какое-то упражнение сегодня закрыто», без области тела.

Дозу выдаёт единица, и сервис знает только перечисленные в `app/text.py`: миллиграммы, МЕ, капли, таблетки, капсулы, ложки, штуки и подобные, по-русски и сокращениями на латинице. «Магний 400» без единицы и «2 пакетика» с незнакомой единицей выйдут как есть.

Закрытую тренировку (`done`) отсюда не изменить. `etch_workout_set` и `etch_workout_status` сначала читают план дня и отказывают: новый план стёр бы сделанные подходы, а `accepted` открыл бы ему дорогу. Повтор `done` с теми же подходами возвращает план без записи. Если тренировку закроют между чтением и записью, новый план остановит ответ 409 самого backend; смену состояния не остановит ничто.

Закрыть тренировку можно с `done_sets` (по числу на упражнение плана) или с `all_as_planned`. Сервис сначала записывает подходы, потом ставит `done`: без подходов backend сохранил бы пустую тренировку. Подходы не записались — `done` не отправляется.

`GET /day/{date}` в самом backend заводит строку дня, если её не было. Чтение дня через MCP делает то же.

## Вход

Claude регистрируется сам, открывает страницу `/login`, владелец вводит пароль. Access-токен живёт час, refresh — 30 дней и меняется при каждом использовании. Через 90 дней после ввода пароля цепочка токенов кончается, даже если Claude обновлял их каждый день (`CHAIN_TTL_S`): пароль понадобится снова.

- Адрес возврата — только `https://claude.ai/api/mcp/auth_callback`, `https://claude.com/api/mcp/auth_callback` и `http://localhost:<порт>/callback` или `http://127.0.0.1:<порт>/callback` для Claude Code.
- Повтор старого refresh-токена или кода гасит всю цепочку токенов. Claude тогда попросит войти снова.
- Пять неверных паролей с одного адреса или тридцать со всех закрывают вход на 15 минут. Под таким перебором не войдёт и владелец, но выданные токены работают. Счётчик живёт в памяти: перезапуск его обнуляет.
- Регистраций с одного адреса — не больше 20 за 15 минут, запросов на вход — столько же; IPv6 считается по /64. Со всех адресов вместе — по 1000. Начатый вход при этом не теряется, а клиент, которого владелец уже впускал, считается отдельно и не удаляется. Пятидесяти адресов хватает, чтобы на 15 минут закрыть регистрацию новых клиентов; выданные токены это не трогает.
- claude.ai регистрируется с адресов, общих для всех его пользователей. Если с такого адреса уже пришли 20 регистраций, первое подключение ждёт до 15 минут.
- Токен выдаётся только для адреса `…/mcp`; чужой `resource` на `/token` получает `invalid_target`.
- Тело запроса — до 256 КБ и не дольше 10 секунд, соединений — до 500.
- В SQLite лежат sha256 токенов, а не токены.

**Выгнать всех:** смените `MCP_OWNER_PASSWORD_HASH` и перезапустите контейнер. Все токены перестанут действовать.

## Настройки

| Переменная | Значение |
|---|---|
| `MCP_OWNER_PASSWORD_HASH` | хэш пароля; без него сервис не стартует |
| `MCP_BACKEND_API_KEY` | ключ backend; compose берёт его из `API_KEY` |
| `MCP_PUBLIC_URL` | `https://etch-mcp.claudemods.space`, без пути; `http` разрешён только для localhost |
| `MCP_BACKEND_URL` | адрес backend, в compose `http://backend:8000` |
| `MCP_DB_PATH` | файл SQLite; рядом с ним лежит `journal.jsonl` |
| `MCP_TRUST_PROXY` | `true` только за Caddy: адрес клиента берётся из `X-Forwarded-For` |

Хэш пароля получает сам владелец. Команда дважды спросит пароль от 12 знаков и напечатает строку `scrypt:…`:

```bash
cd habit-tracker/services/mcp
uv run python -m app.password
```

## Запуск на своей машине

```bash
cd habit-tracker/services/mcp
uv sync
export MCP_PUBLIC_URL=http://localhost:8826 MCP_BACKEND_URL=http://localhost:8000
export MCP_OWNER_PASSWORD_HASH='scrypt:…' MCP_BACKEND_API_KEY='…'
uv run python -m app
```

Проверка: `curl http://localhost:8826/healthz` отвечает `{"status":"ok"}`, а `curl -i -X POST http://localhost:8826/mcp` — 401 с заголовком `WWW-Authenticate`.

Без настоящего backend его заменит поддельный из тестов: `uv run python -m tests.fake_backend 8827`, ключ — `backend-key-for-tests`.

## Выкладка

Сервис стоит за своим профилем `mcp`, поэтому `make up` и `make deploy` его не трогают. Контейнер живёт в отдельной сети `mcp`: видит в ней backend и не видит postgres.

1. DNS: запись `A` для `etch-mcp.claudemods.space` на публичный адрес сервера.
2. Получите хэш пароля командой выше и впишите в `habit-tracker/.env` на сервере строку `MCP_OWNER_PASSWORD_HASH=scrypt:…`. `API_KEY` там уже есть.
3. Выкатите этот же коммит обычным `make deploy`: backend пересоздастся и войдёт в сеть `mcp`. Без этого новый контейнер его не найдёт. Затем поднимите контейнер из `habit-tracker/`:

```bash
export GIT_SHA=$(git -C .. rev-parse HEAD)
docker compose --profile web --profile mcp \
  -f docker-compose.yml -f ../deploy/docker-compose.prod.yml \
  up -d --build --no-deps mcp
```

4. Добавьте в Caddyfile сервера блок из `deploy/Caddyfile.etch-mcp`. Проверьте `caddy validate` и только потом перечитайте настройку: этот Caddy обслуживает и другие сайты.
5. Проверка снаружи: `curl -i -X POST https://etch-mcp.claudemods.space/mcp` отвечает 401, и в `WWW-Authenticate` стоит `resource_metadata="https://etch-mcp.claudemods.space/.well-known/oauth-protected-resource/mcp"`.

Порт 8826 опубликован только на `127.0.0.1`. Если сузить доступ в Caddy до адресов Anthropic, перестанут работать страница входа и Claude Code: они ходят с адреса владельца.

## Подключение

**claude.ai и приложения Claude.** Откройте https://claude.ai/customize/connectors → Add → Add custom connector. Адрес — `https://etch-mcp.claudemods.space/mcp`, вместе с `/mcp`. Client ID и Secret оставьте пустыми; если спросит способ, выберите Automatic registration (DCR). Откроется страница входа Etch: проверьте, что доступ получает `claude.ai`, и введите пароль. Доступ достаётся тому аккаунту claude.ai, из которого начато подключение, а не тому, где открыта страница.

**Claude Code:**

```bash
claude mcp add --transport http etch https://etch-mcp.claudemods.space/mcp
```

Затем `/mcp` внутри Claude Code → `etch` → войти. Страница покажет, что доступ получает программа на этом компьютере.

Разрешайте вход, только если сами начали подключение: ссылку на страницу входа может прислать кто угодно, и пароль откроет Etch его аккаунту.

## Журнал записи

Каждая запись оставляет строку в `/data/journal.jsonl`: время, инструмент, дата, id, исход. Значений, текстов и токенов там нет. `failed` значит, что подтверждения нет; при обрыве связи запись могла пройти.

```bash
docker compose --profile mcp exec mcp cat /data/journal.jsonl
```

## Требования, с которыми сверялись

Прочитано 2026-12-27.

| Документ | Что из него взято |
|---|---|
| [Authentication for connectors](https://claude.com/docs/connectors/building/authentication) | регистрация DCR, PKCE S256, адрес возврата хостовых приложений, `resource` равен введённому адресу, 401 с `resource_metadata`, `invalid_grant` при мёртвом refresh |
| [Client metadata Claude Code](https://claude.ai/oauth/claude-code-client-metadata) | адреса возврата `localhost` и `127.0.0.1`, публичный клиент |
| [Lazy authentication](https://claude.com/docs/connectors/building/lazy-authentication) | loopback сверяется без порта |
| [Building connectors](https://claude.com/docs/connectors/building) | предел размера ответа, отсюда 31 день в `etch_health` |
| [Add unlisted connectors](https://claude.com/docs/connectors/custom/add-unlisted) | шаги подключения |
| [Claude Code MCP](https://code.claude.com/docs/en/mcp) | команда `claude mcp add`, проверка `iss` |
| [MCP: Authorization](https://modelcontextprotocol.io/specification/2026-07-28/basic/authorization) | метаданные ресурса, токен привязан к адресу, `iss` в ответе |
| [MCP: Streamable HTTP](https://modelcontextprotocol.io/specification/2026-07-28/basic/transports/streamable-http) | проверка `Origin`, 403 чужому |

Спецификация 2026-07-28 называет DCR устаревающим и предпочитает Client ID Metadata Documents. Claude поддерживает оба способа; здесь сделан DCR, как решено в тикете.

## Проверки

```bash
uv run ruff check app tests
uv run ruff format --check app tests
uv run mypy --strict app tests
uv run pytest
```
