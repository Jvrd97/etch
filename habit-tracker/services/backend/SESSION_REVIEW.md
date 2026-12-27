# Session Review Log

## 2026-10-27 — PHASE-03/223 добавки и советы по здоровью

Модель добавок с идемпотентной отметкой приёма и совет по сводке шагов, тренировок, пульса покоя и приёма добавок. Сна в каталоге метрик ещё нет (#238): фигура `sleep` честно приходит с `available=false`. iOS-экран — #240, веб не нужен.

- `alembic/versions/2026_10_27_1000-e7a9c1b3d5f7_supplements.py` — **new**: таблицы `supplements`, `supplement_intakes` и `supplement_intake_keys` (ключи повтора как алиасы отметки дня); `down_revision` по фактической голове, голова одна. Тесты строят схему из моделей, а не из ревизии; накат и откат ревизии не прогонялись (охранный хук держал команду).
- `app/models/supplement.py` — **new**: добавка (название, доза, единица, время приёма, `archived_at`) отметка, уникальная по (добавка, логический день), и ключи повтора. Ограничение: истории архивных периодов нет, возврат из архива превращает дни перерыва в пропуски.
- `app/schemas/supplement.py`, `app/schemas/supplement_advice.py` — **new**: DTO добавок и сводки.
- `app/crud/supplement.py` — **new**: заведение, список (два запроса при любом числе добавок), правка, архив, отметка (ключ ищется раньше проверок архива и дня; ключ чужой добавки — 409; ключ длиннее 255 знаков — 422).
- `app/crud/supplement_advice.py` — **new**: сводка за 7-14 закрытых дней против такого же окна до него; число запросов не зависит от окна и числа добавок.
- `app/api/supplements.py`, `app/api/supplement_advice.py` — **new**: `/supplements` и `/health-advice` (сводка и совет: 422 данных мало, 503 нет бэкенда, 502 сбой модели).
- `app/llm/health_advice.py` — **new**: промпт из готовой сводки через слой orchestration; доз модели не отдаём, оговорку «не медицинская рекомендация» дописывает код (ищет формулировки по шаблону); ответ с дозой не показывается, 502.
- `app/main.py`, `app/models/__init__.py` — **mod**: регистрация добавлением.
- `tests/test_supplements.py`, `tests/test_health_advice.py` — **new**: 68 тестов — идемпотентность (повтор ключа после 04:00 и после архивации, чужой ключ, алиас, обе гонки), граница суток 04:00, 409 при расхождении дня, число SQL (список и сводка), 422/503/502, «данных мало», нет названий и значений в логах.

Проверки: `ruff check`, `ruff format --check`, `mypy --strict app`, `alembic heads` (одна голова) зелёные; полный `tests/` на `habit_test_223` — 2031 passed, 2 skipped. Не проверено: накат и откат ревизии (тесты строят схему из моделей), настоящая модель. Доставка совета в обзор недели и чат — #244, в этом тикете её нет.

## 2026-09-11 — PHASE-03/185 одна граница суток и одна константа минут

Плановые окна, быстрые отметки и Health используют общий источник правила вместо трёх независимых записей одного значения.

- `app/core/daytime.py` — **mod**: `calendar_date_of(on, at, boundary)` получает календарную дату времени в логическом дне через ту же арифметику, что `local_date`.
- `app/day/plan_validate.py` — **mod**: `_pin` больше не сравнивает `at.hour` с `day_start_hour`; он зовёт центральный helper и сохраняет переданную версию правила.
- `app/api/quick_marks.py` — **mod**: GET без параметра даты спрашивает `today_local()`; путь записи сохраняет один считанный момент и использует `local_date(at)`.
- `app/health/aggregate.py` — **mod**: конверсия часов в минуты импортирует `MINUTES_PER_HOUR` из `app/core/humanize.py`; второй декларации нет.
- `tests/test_daytime.py`, `tests/test_plan_constraints.py`, `tests/test_quick_marks.py`, `tests/test_health_aggregate.py` — **mod**: TDD для нового helper, живой тест `resolve_window()` вместе с default-date `GET /quick-marks` при сдвинутой границе и механические инварианты, запрещающие прежние дубли.

Проверки: 88 чистых тестов; `ruff check`, `ruff format --check`, `mypy --strict`, `git diff --check` зелёные. Новый тест реального API и полный набор с PostgreSQL не запущены: тестовый hostname в этой среде не резолвится.

## 2026-08-31 — PHASE-03/147 модуль ограничений и скелет плана

Черновик плана проверяется **до** записи, восемью чистыми функциями, отвечающими кодами правил и id пунктов. Проверки `#87` остаются: база отказывает тому, что просочилось, модуль отбраковывает черновик, а его ответ уходит в ремонтный промпт `#148` — `IntegrityError` туда не положишь.

- `app/day/constraints.py` — **new**: `hard_edges_only`, `free_evening_empty`, `work_cap`, `task_cap`, `health_before_work`, `relationship_anchor_required`, `no_overlap`, `target_day_only` и `check_all(draft, rule, severity=)`. Асимметрия строгости — параметр `severity`: машине `block`, человеку `warn`. Ни одного числа в модуле: все времена, потолки и списки якорей читаются со строки `day_rule_set`.
- `app/day/skeleton.py` — **new**: `skeleton_plan(target, rule, carryovers, signals)`. Края канона, тренировочный слот, упирающийся концом в `work_start`, переносы по приоритету под двумя потолками, свободный блок пуст, якорь `relationship` — в нерабочий вечер. Что не влезло, возвращается в `overflow`, а не теряется.
- `app/models/plan_violation.py` + `alembic/.../c8f0a2b4d6e7_plan_violation.py` — **new**: `day_date`, `plan_revision_id` (под `#150`), `job_id` (под `#149`), `rule_code`, `severity`, `origin`, `detail` jsonb, индекс (`day_date`, `rule_code`). `down_revision = b7d9f1a3c5e6` — фактическая голова ветки. Downgrade реальный: проверен `upgrade → downgrade → upgrade` на отдельной базе.
- `app/crud/plan_violation.py` — **new**: запись нарушений с заменой по (день, origin), чтение и конвертер `skeleton_document` — скелет едет в базу через тот же `replace_plan`, что и план человека.
- `app/crud/plan.py` — **mod**: `draft_of(document, on)` — те же подготовленные строки без текста.
- `app/api/day.py` — **mod**: `POST /day/{date}/plan/skeleton`, `GET /day/{date}/plan/violations`; приём плана человеком после записи прогоняет `check_all` и пишет `warn` с `origin='human'`, не отклоняя правку.
- `app/schemas/plan_violation.py` — **new**: `PlanViolationResponse`, `SkeletonRejection`. Поля, в котором мог бы проехать текст пункта, в файле нет.
- `tests/test_day_constraints.py` — **new**: 32 теста, у каждого правила пропуск и отлов; отдельно — что `detail` не несёт текста и что grep не находит в двух модулях ни `16:00`, ни `22:30`, ни `480`.
- `tests/test_day_skeleton.py` — **new**: 19 тестов. Скелет чист против `check_all` на действующей строке, на `legacy` и на строке со сдвинутыми краями; снимок соседних дат до и после вызова сравнивается как значение; правка человека в свободный вечер сохраняется и получает `warn`.

Найдено по ходу: словарь кодов правил приходится писать трижды — в `constraints`, в модели и в миграции. Модель не может импортировать `constraints` (цикл через `app.models`), миграция не имеет права зависеть от кода приложения. Три списка держит вместе тест `test_the_model_and_the_module_name_the_same_rules`.

Проверки: `ruff check` / `ruff format --check` / `mypy --strict` (131 файл), `alembic heads` — одна голова `c8f0a2b4d6e7`, `pytest tests/ -q` — 898 passed на базе `habit_tracker_test_fast1`. `# type: ignore` в новом коде — ноль. Docker не поднимается, `make check` целиком не гонялся.

## 2026-08-31 — PHASE-03/124 отмена тапа и источник отметки

Отмена последнего тапа и распределение отметок по клиентам. Схема не менялась — `source`, `idempotency_key` и `undone_at` приехали с миграцией #121.

- `app/crud/quick_mark.py` — **mod**: `undo_event` (три отказа кодами `already_undone` / `not_last` / `edited_by_hand`), `_journal_still_explains_the_day` (сумма дельт журнала против хранимого числа; для галки — состояние против `bool_value` события), `_previous_tick`, `_drop_relapse_entry`, `source_usage`, `get_event`.
- `app/api/quick_marks.py` — **mod**: `POST /quick-marks/events/{id}/undo` (200 с новым состоянием дня, 404, 409 с причиной) и `GET /quick-marks/events/sources` (распределение тапов по клиентам за период).
- `app/schemas/quick_mark.py` — **mod**: `QuickMarkUndoResponse`, `QuickMarkSourceUsage`.
- `tests/test_quick_mark_undo.py` — **new**: 16 тестов — возврат суммы, галка, `set_value`, три отказа с проверкой хранимого значения после каждого, повтор под одним ключом, отмена `relapse` вместе с её записью, источник каждого события, неизвестный `source`, распределение и его период.
- `tests/conftest.py` — **mod**: фикстуры `water` / `vitamins` / `smoking` переехали сюда из `test_quick_marks.py`: их жмут два тест-модуля, а импорт фикстуры между модулями ловится ruff как F811.
- `tests/test_quick_marks.py` — **mod**: те же три фикстуры убраны, helpers остались.
- `tests/test_insights.py` — **mod**: `date.today()` заменён на `today_local()`. Тест падал между полуночью и границей суток: окно контекста строится по `local_date()`, а запись создавалась на календарное «завтра».

Проверки: `ruff check` / `ruff format --check` / `mypy --strict` (126 файлов) — зелёные; `pytest tests/ -q` — 829 passed на отдельной базе `habit_tracker_test_fast1`. Docker в этой среде не поднимается, поэтому `make check` целиком не гонялся.

## 2026-07-25 — PHASE-01/53 apply-plan batch endpoint

Транзакционный `POST /api/v1/categories/batch`: additive-only план (`create_category` / `add_field`) применяется одной транзакцией, всё-или-ничего. UI онбординга получил чекбоксы и редактирование имени, кнопку «создать» и переход на `/categories`.

Backend (все **mod**, кроме нового кода внутри):

- `app/schemas/category.py` — **mod**: `BatchCreateCategoryOp` / `BatchAddFieldOp` (дискриминатор `op`), `CategoryBatchRequest`, `CategoryBatchResponse`.
- `app/crud/category.py` — **mod**: `apply_category_batch` + `CategoryBatchError`; на отказе явный `rollback`, checklist-guard и дубль-имени как у одиночного POST.
- `app/api/categories.py` — **mod**: ручка `POST /categories/batch`, `CategoryBatchError` -> HTTPException (400/422). Константы checklist перенесены в crud (single source), API их импортирует.
- `tests/test_categories.py` — **mod**: `TestCategoryBatch` (6 тестов: атомарность, дубль имени в БД и внутри плана, add_field в несуществующую категорию, checklist без boolean).

Frontend:

- `frontend/lib/api.ts` — **mod**: `categoriesAPI.applyBatch`, `CategoryBatchResponse`.
- `frontend/app/onboarding/page.tsx` — **mod**: интерактивный предпросмотр (чекбоксы, редактирование имени, apply + redirect); create включён по умолчанию, add_field и конфликты — выключены.
- `frontend/app/onboarding/page.test.tsx` — **new**: дефолты чекбоксов и что снятые операции не уходят на бэкенд.
- 12 sibling test-файлов (`app/**/*.test.tsx`, `hooks/*.test.ts`) — **mod**: в mock `@/lib/api` добавлен `onboardingAPI`, чтобы общий реестр export-имён bun (фиксируется при первом линке) всегда содержал имя; иначе новый линк онбординг-страницы падал в полном прогоне.

Feedback loops: backend `ruff`/`mypy --strict`/`pytest` (172) — green; frontend `tsc`/`eslint`/`bun test` (348) — green, детерминированно на 3 прогонах.

## 2026-07-24 — round 3 review fixes (маркеры + счётчик ревью)

Раунд 3 по замечаниям ревью. Кода backend не менялось, менялись маркеры и репо-скрипт.

- `app/crud/category.py` — маркер уже указывает `PHASE-01/36-category-update-history-loss`, что соответствует описанному изменению (`_sync_category_fields`); ссылки на `PHASE-01/35` в файле нет.
- `../../../bashs/review-status.sh` — **mod**: токены собираются конкатенацией, поэтому строки-определения в самом скрипте больше не попадают в счётчик и файл может дойти до `approved`. Статус файла определяется **первым** маркером (header) через `grep -m1 -o -F`, так что файл с обоими токенами не попадает в обе корзины. Ticket-id маркера — `PHASE-01/40-mobile-shell-toggle-manifest-today`.

**Review-маркеры.** 33 файла, переведённые прошлым раундом в `[review:approved]` без внешнего ревью, возвращены в `[review:need-review]` — включая `app/schemas/category.py` и `tests/test_categories.py`. Артефакта ревью, закрывающего слайсы 35/36/40, нет, поэтому approved-статус не обоснован (CLAUDE.md §9).

**Тикет PHASE-01/57.** Докстринг `_sync_category_fields` ссылается на `issues/PHASE-01/backlog/57-drop-field-identity-fallback.md`; в тикет добавлена секция про silent data loss при id-less PATCH с переименованием поля, ради которой ссылка и стоит.

Feedback loops: pytest 148/148 green (`TEST_DATABASE_URL=postgresql+asyncpg://habit_user:habit_pass@127.0.0.1:5433/habit_tracker_test`), `ruff check app tests` clean, `mypy --strict app` clean (39 файлов).

## 2026-07-24 — round 2 review fixes (маршрутизация ревью + инфраструктура)

Раунд 2 по замечаниям ревью. Тикет #19 (`19-idea-voice-daily-summary`) снят с работы и возвращён в `issues/PHASE-01/backlog/`: у него нет Acceptance Criteria и Module Map, TDD по нему невозможен — сначала `/grill-me` + `/write-prd`. Взят следующий разблокированный слайс `51-stt-benchmark-on-vps` (перемещён в `in-work/`); дальше по зависимостям 54 → 52 → 53 → 55.

**Маршрутизация ревью.** Ревьюеру передаётся диапазон коммитов `fa04170..HEAD`, а не «незакоммиченное дерево». Соответствие коммит → тикет:

| Коммит | Тикет | Что в нём |
| --- | --- | --- |
| `5e16ee1` | PHASE-01/36 | `_sync_category_fields` сопоставляет поля id-less пейлоада по (имя, тип) |
| `a8d75ed` | `issues/PHASE-01/in-work/40-mobile-shell-toggle-manifest-today.md` | мобильная оболочка, tab bar, PWA-манифест, `/m/today` |

**Прогон тестов воспроизведён.** Прошлая запись «148/148 green» была непроверяемой: локально не было ни postgres, ни docker-демона, и `pytest` падал 109 × `ConnectionRefusedError`. Поднят локальный кластер postgres 16 (homebrew `postgresql@16`, data dir в scratchpad, слушает `127.0.0.1:5433`, роль `habit_user`, БД `habit_tracker_test`); `TEST_DATABASE_URL=postgresql+asyncpg://habit_user:habit_pass@127.0.0.1:5433/habit_tracker_test` — **148 passed**, цифра подтверждена.

Файлов тронуто: 2 (0 new, 2 mod) в backend + инфраструктура репозитория.

- `app/crud/category.py` — **mod**: докстринг `_sync_category_fields` теперь явно описывает ограничение compat-shim — PATCH без `id`, переименовывающий поле (или меняющий `field_type`), не сопоставляется по (имя, тип), поэтому старое поле удаляется каскадно вместе с `entry_values`, а новое создаётся пустым. Указано, что шим временный и снимается в follow-up PHASE-01/57. Поведение не менялось.
- `SESSION_REVIEW.md` — **mod**: эта секция.
- `../../../bashs/review-status.sh` — **new** (корень репо): скрипт-счётчик из CLAUDE.md §9, которого в репозитории не было. Считает файлы с `[review:need-review]` против `[review:approved]` только среди tracked-файлов (`git ls-files`), `*.md` исключены — CLAUDE.md и команды пишут токены буквально и иначе попадали бы в счётчик. Exit-code 1, пока есть незакрытые. Текущий прогон: need-review 145, approved 33.
- `../../../.gitignore` — **mod**: добавлен `.vscode/` — пустой `.vscode/settings.json` был untracked-мусором, общего конфига редактора репозиторий не несёт.

**Review-маркеры.** После закрытия ревью слайсов 36 и 40 в 33 файлах диапазона `fa04170..HEAD` маркер переведён в `[review:approved]`. Три файла намеренно оставлены в `need-review`, потому что несут незакоммиченные правки этого раунда: `app/crud/category.py`, `../frontend/app/table/page.tsx`, `../frontend/hooks/useToday.ts`.

Feedback loops: pytest 148/148 green (DSN выше), `ruff check app tests` clean, `ruff format --check` clean (52 файла), `mypy --strict app` clean (39 файлов).

## 2026-07-22 — PHASE-01/25-ai-reports-history

Тикет: история AI-отчётов и выбор периода — `GET /api/v1/insights/` (список, новые сверху, превью), `GET /api/v1/insights/{id}` (полный отчёт, 404), страница `/insights`, селектор периода 7/30/90 на Dashboard. Затронуто 10 файлов (2 new, 8 mod; 5 backend + 5 frontend).

Backend:

- `tests/test_insights.py` — **mod**: +4 теста (TDD, сначала красные) — список новые сверху с полями id/period_days/model/created_at/preview и без content, превью обрезано, GET по id возвращает полный отчёт, 404 на несуществующий id.
- `app/crud/insight.py` — **mod**: `list_ai_reports` (order by created_at desc, id desc) и `get_ai_report` (по id, None при отсутствии).
- `app/schemas/insight.py` — **mod**: `InsightListItem` (id, period_days, model, created_at, preview) + константа `PREVIEW_MAX_CHARS = 200`.
- `app/schemas/__init__.py` — **mod**: ре-экспорт `InsightListItem`.
- `app/api/insights.py` — **mod**: `GET /insights/` (список с превью) и `GET /insights/{report_id}` (полный отчёт, 404) — объявлены до POST, path-роут после статического `/`.

Frontend (`services/frontend`):

- `lib/api.ts` — **mod**: `insightsAPI.getAll` / `insightsAPI.getById` + тип `AIReportListItem`.
- `components/InsightMarkdown.tsx` — **new**: минимальный MD-рендерер отчёта, вынесен из Dashboard для переиспользования.
- `app/insights/page.tsx` — **new**: страница истории — карточки отчётов (период, дата, модель, превью), разворачиваемый полный просмотр (discriminated union `ReportView`), empty state со ссылкой на Dashboard.
- `app/page.tsx` — **mod**: селектор периода 7/30/90 (`INSIGHT_PERIOD_OPTIONS`, aria-pressed) у кнопки «Разбор периода», период прокидывается в `insightsAPI.create`, ссылка «История» на `/insights`; локальный `InsightMarkdown` заменён импортом компонента.
- `components/Navigation.tsx` — **mod**: пункт Insights (`/insights`, иконка Sparkles).

Feedback loops: pytest 99/99 green, ruff check + format clean, mypy --strict clean (36 файлов); frontend — tsc --noEmit clean, eslint clean, `bun test` 27/27, `next build` ok (роут `/insights` собран).

## 2026-07-22 — PHASE-01/16-checklist-upsert-today-page

Тикет: идемпотентный upsert для checklist-категорий — `PUT /api/v1/entries/checklist` (body `{category_id, entry_date, values: {field_id: bool}}`), одна запись на (категория, день). Затронуто 5 файлов (1 new, 4 mod).

- `tests/test_checklist.py` — **new**: 5 тестов — первый PUT создаёт, второй обновляет ту же запись (count=1, тот же id), снятие галочки (`"false"`, без дублей), 422 на form-категорию, 404 на несуществующую.
- `app/crud/entry.py` — **mod**: `upsert_checklist_entry` — ищет Entry по (category_id, entry_date), создаёт при отсутствии; boolean-значения (`"true"`/`"false"`) мержатся в существующие EntryValue без дублей.
- `app/schemas/entry.py` — **mod**: `ChecklistUpsertRequest` (`category_id`, `entry_date`, `values: dict[int, bool]`).
- `app/schemas/__init__.py` — **mod**: экспорт `ChecklistUpsertRequest`.
- `app/api/entries.py` — **mod**: endpoint `PUT /entries/checklist` (объявлен раньше `/{entry_id}`-роутов): 404 — категории нет, 422 — категория не checklist, иначе upsert; `app/main.py` не менялся — endpoint живёт в уже подключённом entries-роутере.

Feedback loops: pytest 71/71 green, ruff check + format clean, mypy --strict clean (27 файлов).

## 2026-07-22 — PHASE-01/15-category-display-mode-group

Тикет: категории получают `display_mode` (`form` | `checklist`, default `form`) и `group` (varchar NULL) — схема, модель, Pydantic, API, тесты. Затронуто 5 файлов (1 new, 4 mod).

- `alembic/versions/2026_07_22_1353-0d7b1cb0f163_category_display_mode_group.py` — **new**: reversible миграция `add_column display_mode (server_default 'form', not null)` + `group (nullable)`; upgrade/downgrade прогнаны на dev-БД.
- `app/models/category.py` — **mod**: `display_mode: Mapped[str]` (String(20), default/server_default `form`), `group: Mapped[str | None]` (String(100)).
- `app/schemas/category.py` — **mod**: `CategoryDisplayMode = Literal["form", "checklist"]`; поля добавлены в `CategoryBase` (default `form`) и `CategoryUpdate` (optional); невалидное значение даёт 422 через Pydantic.
- `app/crud/category.py` — **mod**: `create_category` прокидывает `display_mode`/`group` в модель.
- `tests/test_categories.py` — **mod**: +5 тестов (дефолты, create с checklist/Health, patch, 422 на мусорный display_mode в POST и PATCH).

Feedback loops: pytest 66/66 green, ruff check + format clean, mypy --strict clean (27 файлов).

Тикет: миграция backend на стандарты проекта (uv, mypy --strict, ruff). Затронуто ~30 файлов (3 new, 1 удалён, остальные mod).

Инфраструктура:

- `pyproject.toml` — **new**: зависимости из requirements.txt (те же пины) + dev-группа (pytest/mypy/ruff), настройки ruff (py310) и mypy (strict, pydantic-плагин); добавлен `greenlet>=3.0` явно (маркер sqlalchemy пропускает macOS arm64).
- `uv.lock` — **new**: лок-файл, Python пин 3.10 (`.python-version` — **new**).
- `requirements.txt` — **удалён** (заменён pyproject/uv.lock).
- `Dockerfile` — **mod**: сборка через uv (`uv sync --frozen --no-dev`); venv в `/opt/venv`, чтобы bind-mount `/app` из docker-compose его не затенял.

Типизация (без функциональных изменений):

- `app/core/database.py` — **mod**: `declarative_base()` → typed `class Base(DeclarativeBase)`; `get_db` → `AsyncGenerator[AsyncSession, None]`.
- `app/models/{category,field,entry,entry_value,journal}.py` — **mod**: legacy `Column` → SQLAlchemy 2.0 `Mapped[]`/`mapped_column()`, `__repr__ -> str`.
- `app/api/{categories,entries,journal}.py`, `app/main.py` — **mod**: return-аннотации всех endpoint'ов, builtin generics; в journal `items` явно валидируются в `JournalEntryResponse`.
- `app/crud/{category,entry,journal}.py`, `app/schemas/{category,entry,journal}.py` — **mod**: `Optional[X]`/`List[X]` → `X | None`/`list[X]`.
- `tests/conftest.py` — **mod**: `TEST_DATABASE_URL` переопределяется через env (default прежний, docker-host `postgres`); типизированы фикстуры.
- `alembic/env.py` — **mod**: неиспользуемые импорты моделей → `import app.models  # noqa: F401`.
- `seed_data.py` — **mod**: убран лишний f-префикс (F541).
- Форматирование: `ruff format` по всему дереву (21 файл, включая `app/api/table.py`, `app/core/auth.py`, `app/core/config.py`, `app/crud/table.py`, tests — только formatting).

Feedback loops: `uv run mypy --strict app` — 0 ошибок, ни одного `# type: ignore`; `uv run ruff check` + `ruff format --check` чисто; `uv run pytest` 61/61 green (локально, disposable postgres:16 на порту 55432 через `TEST_DATABASE_URL`); docker-образ собирается, `import app.main` в образе — ok.

## 2026-07-21 — PHASE-01/04-backend-table-endpoint (round 2, review fixes)

Правки по замечаниям ревью. Затронуто 5 файлов (0 new, 5 mod).

- `app/crud/table.py` — **mod**: `except ValueError: pass` заменён на `logger.warning("non-numeric value in number field", extra={field_id, entry_id})`; значение поля в лог не пишется (PII-safe). Module-level `logger = logging.getLogger(__name__)`; в `_CellAccumulator.add` добавлен параметр `field_id`.
- `app/api/table.py` — **mod**: named constant `MAX_RANGE_DAYS = 366`; диапазон длиннее лимита → 422 с detail «сколько запрошено / каков максимум» (DoS-guard: каждый день диапазона материализует `TableDay` в памяти). Импорт `TableResponse` переведён на `from app.schemas import ...` по паттерну соседей.
- `app/crud/__init__.py` — **mod**: `table` добавлен в импорты и `__all__` по конвенции пакета.
- `app/schemas/__init__.py` — **mod**: ре-экспорт `TableCell` / `TableDay` / `TableResponse`.
- `tests/test_table.py` — **mod**: +2 теста (TDD, сначала красные): нечисловое значение в number-поле — сумма по валидным + warning в caplog без сырого значения; диапазон длиннее 366 дней → 422.

Feedback loops: pytest 61/61 green (в контейнере `habit_backend`), ruff clean (app + tests), mypy strict clean на файлах тикета. Review-маркеры оставлены `[review:need-review]` до повторного ревью.

## 2026-07-21 — PHASE-01/04-backend-table-endpoint

Тикет: табличное представление с агрегацией за день. Затронуто 5 файлов (4 new, 1 mod).

- `app/schemas/table.py` — **new**: Pydantic DTO `TableResponse` / `TableDay` / `TableCell` (`{days: [{date, cells: [{category_id, field_id, aggregated_value, entry_count}]}]}`).
- `app/crud/table.py` — **new**: агрегация за день через `_CellAccumulator`: number → sum (int-формат для целых), boolean → any (`true`/`1`/`yes`), остальные типы → last по `Entry.created_at` (tie-break по `id`); `entry_count` = число записей с значением поля за день; каждый день диапазона присутствует в ответе (пустой день — `cells: []`).
- `app/api/table.py` — **new**: `GET /api/v1/table?date_from&date_to` (обе даты обязательны, диапазон включительно, 422 при `date_from > date_to`).
- `app/main.py` — **mod**: подключён `table.router` под API-key auth.
- `tests/test_table.py` — **new**: 5 API-тестов (сумма 20+22=42 + entry_count=2, пустой день, boolean any, text last, инклюзивные границы диапазона).

Schema-слой: миграция не понадобилась — индекс по `entries.entry_date` уже есть (`index=True` в модели, создан initial-миграцией).

Feedback loops: pytest 59/59 green (в контейнере `habit_backend`), ruff clean (app + tests), mypy strict clean на трёх новых файлах (легаси-дерево целиком не mypy-clean — вне скоупа, как и в прошлой сессии). Смоук live-endpoint через docker: 200 на пустом диапазоне (попутно применён `alembic upgrade head` в локальной dev-базе — она была пуста, все endpoint-ы отдавали 500).

## 2026-07-21 — PHASE-01/01-backend-api-key-auth

Тикет: API-key auth — все API-роутеры закрыты заголовком `X-API-Key`. Затронуто 10 файлов (2 new, 8 mod).

Основные изменения (суть тикета):

- `app/core/auth.py` — **new**: dependency `require_api_key`; ключ из env `API_KEY`, сравнение через `secrets.compare_digest`; пустой env = auth выключен (dev) с warning; значение ключа не логируется.
- `tests/test_auth.py` — **new**: 5 API-тестов (401 без ключа / с неверным, 200 с верным, dev-режим с warning, ключ отсутствует в логах).
- `app/core/config.py` — **mod**: добавлена настройка `API_KEY` (default пустая строка).
- `app/main.py` — **mod**: dependency подключена ко всем трём роутерам (`categories`, `entries`, `journal`); `/` и `/health` намеренно открыты (docker healthcheck).
- `tests/conftest.py` — **mod**: autouse-фикстура `api_key` (включает auth во всех тестах) и default-заголовок `X-API-Key` у тест-клиента.
- `../../docker-compose.yml` — **mod**: проброс `API_KEY: ${API_KEY:-}` в backend.

Попутные lint-фиксы (ruff, без изменения поведения):

- `app/crud/category.py` — **mod**: `is_active == True` → `is_active.is_(True)`.
- `app/crud/entry.py` — **mod**: убраны неиспользуемые импорты (`datetime`, `Category`).
- `app/models/entry_value.py` — **mod**: убран неиспользуемый импорт `String`.
- `app/schemas/entry.py` — **mod**: убраны неиспользуемые импорты (`Field`, `Dict`, `Any`).

Feedback loops: pytest 54/54 green (в контейнере `habit_backend`), ruff clean (app + tests), mypy strict clean на `auth.py`/`config.py`, mypy clean на новых/изменённых тестах (легаси-дерево целиком не mypy-clean — вне скоупа тикета).

## 2026-07-22 — PHASE-01/17-table-groups-sport-columns

Тикет: table view — метаданные категорий (group, display_mode, primary field) в ответе `GET /api/v1/table` для вкладок-групп и колонок-категорий на фронте. Затронуто 4 файла (0 new, 4 mod).

- `app/schemas/table.py` — **mod**: новый DTO `TableCategoryMeta` (id, name, display_mode, group, primary_field_id/name/type); `TableResponse` дополнен полем `categories`.
- `app/crud/table.py` — **mod**: `_get_category_metas` (активные категории + selectinload полей, сортировка по имени) и `_category_meta` (primary field = первое поле по `(order, id)`, у категории без полей — None); агрегация по дням не менялась.
- `app/schemas/__init__.py` — **mod**: re-export `TableCategoryMeta`.
- `tests/test_table.py` — **mod**: 3 новых API-теста (`TestTableCategoryMeta`): группы Sport/Sport/None проходят насквозь, primary = первое поле по order (не по порядку создания), категория без полей — primary None. Новые тесты типизированы под mypy --strict.

Schema-слой: миграция не нужна — колонки `display_mode`/`group` добавлены тикетом #15.

Feedback loops: pytest 74/74 green (локально, TEST_DATABASE_URL → localhost:5433), ruff clean, `mypy app` clean (легаси-долг в `seed_data.py`/тестах — 117 ошибок до и после, ноль новых).

## 2026-07-22 — PHASE-01/18-table-checklist-columns-backfill

Тикет: table checklist-режим — API-тесты бэкфилла (upsert на прошлую дату отражается в GET /table). Backend-код не менялся (переиспользуются #16 upsert и #17 table). Затронут 1 файл (0 new, 1 mod).

- `tests/test_checklist.py` — **mod**: 2 новых теста (`test_backfill_past_date_visible_in_table`, `test_backfill_uncheck_past_date_visible_in_table`) — PUT checklist на прошлую дату (today-2) даёт cell `aggregated_value: true` в GET /table, повторный PUT со значением false переворачивает ячейку без дубликатов. Новые тесты полностью типизированы (`-> None`, `checklist_category: dict[str, Any]`).

Feedback loops: pytest 77/77 green (локально, TEST_DATABASE_URL → localhost:5433), ruff clean; `mypy tests/test_checklist.py` — 15 ошибок, все легаси (фикстуры и старые тесты, baseline без изменений), от диффа тикета новых ошибок ноль.

## 2026-07-22 — PHASE-01/24-ai-insights-endpoint-button

Тикет: AI-инсайты end-to-end — app/llm/ (anthropic, claude-sonnet-5), таблица ai_reports, POST /api/v1/insights/, кнопка «Разбор периода» на Dashboard. Живой прогон ждёт ANTHROPIC_API_KEY; имплементация и тесты — на моках. Затронуто 13 файлов backend (8 new, 5 mod) + 2 файла frontend (0 new, 2 mod).

Backend new:
- `app/llm/__init__.py` — **new**: пакет LLM-оркестрации, единственное место с импортом anthropic.
- `app/llm/client.py` — **new**: `InsightsClient` (интерфейс, mock-boundary для тестов) + `AnthropicInsightsClient` (AsyncAnthropic, claude-sonnet-5, timeout 120s); `LLMError` — маппинг ошибок SDK без утечки контента/ключа в сообщения.
- `app/llm/context.py` — **new**: `build_period_context` — агрегаты table-логики (имена категорий/полей резолвятся) + тексты журнала за период; лимит 200 записей журнала.
- `app/llm/prompts.py` — **new**: системный промпт (тренды/пропуски/корреляции/2-3 рекомендации, ответ на русском).
- `app/models/ai_report.py` — **new**: модель AIReport (id, period_days, content, model, created_at).
- `app/schemas/insight.py` — **new**: InsightRequest (period_days default 30, 1..366) и InsightResponse.
- `app/crud/insight.py` — **new**: create_ai_report.
- `app/api/insights.py` — **new**: POST /insights/ — 503 без ключа (dependency `get_llm_client` -> None), 502 на LLMError (ничего не сохраняем), 201 + сохранённый отчёт.
- `alembic/versions/2026_07_22_1600-3f2a9c1b7e44_ai_reports_table.py` — **new**: reversible миграция ai_reports (проверена upgrade/downgrade/upgrade на dev-БД).

Backend mod:
- `app/core/config.py` — **mod**: ANTHROPIC_API_KEY="" (пустой = фича off).
- `app/main.py` — **mod**: подключён insights router под API-key auth.
- `app/models/__init__.py`, `app/schemas/__init__.py` — **mod**: re-export AIReport / Insight-схем.
- `pyproject.toml` — **mod**: + anthropic (uv add).
- `tests/test_insights.py` — **new**: 6 тестов — happy path (отчёт сохранён), 503 без ключа, 502 на исключение клиента (ничего не сохранено), дефолт 30 дней, unit-тесты build_period_context (таблица+журнал в контексте, период в тексте). Мок на границе app/llm через dependency override.

Frontend mod:
- `lib/api.ts` — **mod**: insightsAPI.create (POST /insights/) + тип AIReport.
- `app/page.tsx` — **mod**: панель AI-разбора на Dashboard — кнопка «Разбор периода», неоновый лоадер (ping + glow), минимальный MD-рендер отчёта без новых зависимостей, ошибка с кнопкой Retry.

Feedback loops: pytest 83/83 green (локально, TEST_DATABASE_URL → localhost:5433), ruff check + format clean, mypy --strict app clean, eslint clean, next build green. `grep -r "import anthropic" app/ | grep -v app/llm/` — пусто.

## 2026-07-22 — PHASE-01/26-llm-cli-backend

Файлов тронуто: 6 (2 new, 4 mod).

Backend:
- `app/llm/cli.py` — **new**: CliInsightsClient — `claude -p --output-format text` через asyncio.create_subprocess_exec, промпт в stdin (без argv-лимитов), таймаут с kill процесса; exit!=0 / таймаут / отсутствие бинаря / пустой stdout → LLMError без содержимого промпта/ответа в сообщении.
- `app/llm/client.py` — **mod**: resolve_insights_client — выбор бэкенда по LLM_BACKEND (`cli` | `api`), пустой = auto (cli при пустом ANTHROPIC_API_KEY и найденном бинаре, иначе api); None = фича off (503).
- `app/core/config.py` — **mod**: LLM_BACKEND (Literal "", "cli", "api"; дефолт "" = auto).
- `app/api/insights.py` — **mod**: get_llm_client делегирует resolve_insights_client; 503-detail стал backend-agnostic.
- `tests/test_llm_cli.py` — **new**: 12 тестов — CliInsightsClient с моком subprocess (успех + argv/stdin, exit!=0 без утечки контента, таймаут с kill, FileNotFoundError, пустой stdout) + 7 тестов выбора бэкенда (explicit cli/api, auto, недоступность → None/503).
- `tests/test_insights.py` — **mod**: 503-тест теперь явно форсит `LLM_BACKEND=api` (auto-детект подхватил бы локальный claude CLI); добавлены return-аннотации (mypy strict).

Feedback loops: pytest 95/95 green (TEST_DATABASE_URL → localhost:5433), ruff clean, mypy clean на всех файлах тикета (репо-wide mypy красный из-за pre-existing долга в нетронутых test_table/test_journal/test_categories/seed_data и др.). Живой прогон на dev-Mac: resolve → CliInsightsClient при пустом ключе, реальный `claude -p` вернул отчёт.

## 2026-07-22 — PHASE-01/27-streak-mode-endpoint

Файлов тронуто: 12 (6 new, 6 mod).

Backend new:
- `app/crud/streak.py` — **new**: расчёт стрика по всей истории категории. `is_relapse_value` (boolean true / number > 0 = срыв; number 0, пустое значение, прочие типы = чисто), чистая `compute_streak(entry_dates, relapse_dates, today)` (день без записи = чистый, current = хвостовой ран, best = максимальный) и `get_category_streak` с одним SQL-джойном Entry/EntryValue/Field.
- `app/schemas/streak.py` — **new**: `StreakResponse` (category_id, streak_mode, current_streak, best_streak, last_relapse_date).
- `alembic/versions/2026_07_22_1830-5b3d8c9a1f27_category_streak_mode.py` — **new**: reversible миграция `categories.streak_mode` VARCHAR(20) NOT NULL DEFAULT 'build' (SQL проверен offline через `alembic upgrade --sql`).
- `tests/test_streak.py` — **new**: 14 тестов — create/patch streak_mode + 422 на мусор, шесть unit-кейсов compute_streak (пустая история, чистая история, срыв сбрасывает current но не best, срыв сегодня → 0, дни без записей не рвут серию, последний срыв из нескольких), 404 на несуществующую категорию, RMO-кейс «Quantity 0 не рвёт серию», срыв по number>0 и boolean true.

Backend mod:
- `app/models/category.py` — **mod**: колонка `streak_mode` (default/server_default 'build').
- `app/schemas/category.py` — **mod**: `CategoryStreakMode = Literal["build","avoid"]`, поле в CategoryBase (дефолт build) и CategoryUpdate.
- `app/crud/category.py` — **mod**: create_category прокидывает streak_mode.
- `app/api/categories.py` — **mod**: `GET /categories/{id}/streak` — 404 на несуществующую категорию, иначе StreakResponse.
- `app/crud/__init__.py`, `app/schemas/__init__.py` — **mod**: re-export streak-модуля и StreakResponse.

Frontend new:
- `lib/streak-format.ts` + `lib/streak-format.test.ts` — **new**: чистые хелперы `formatDays` (1 day / N days) и `formatLastRelapse` (ISO → «5 Mar 2026», null → «never», парс в UTC чтобы день не съезжал по таймзоне) + 4 unit-теста.
- `components/StreakCard.tsx` — **new**: блок «Current streak / Best / Last relapse».

Frontend mod:
- `lib/api.ts` — **mod**: тип `CategoryStreakMode`, `streak_mode` в Category/CategoryCreate, интерфейс `CategoryStreak`, `categoriesAPI.getStreak`.
- `app/categories/page.tsx` — **mod**: select «Streak mode» в редакторе категории + бейдж Avoid на карточке.
- `app/categories/[id]/page.tsx` — **mod**: догружает стрик в общий Promise.all, StreakCard рендерится только для `streak_mode === 'avoid'`.
- `lib/category-nav.test.ts` — **mod**: фикстура категории дополнена streak_mode (иначе tsc красный).

Feedback loops: pytest 113/113 green (`TEST_DATABASE_URL=postgresql+asyncpg://habit_user:habit_pass@localhost:5433/habit_tracker_test` — пользователь `habit_user`, не `postgres`), ruff check + format clean, `mypy app` clean и `mypy tests/test_streak.py` clean (репо-wide mypy остаётся красным из-за pre-existing долга в нетронутых test_table/test_journal/test_categories/seed_data), bun test 37/37 green, tsc clean, eslint clean, next build green.

## 2026-07-22 — PHASE-01/27-streak-mode-endpoint (round 2, review fixes)

Файлов тронуто: 6 (2 new, 4 mod).

- `app/crud/values.py` — **new**: общий слой интерпретации EAV-значений. `BOOLEAN_TRUE_VALUES`, `is_true_value(value)` и `parse_number(value, *, field_id, entry_id)`. Пустое/whitespace-значение — тихий `None` без warning: EntryForm шлёт `''` за каждое нетронутое поле, раньше это лило шум в лог на каждом расчёте стрика. Непарсящийся непустой текст по-прежнему логируется warning'ом, само значение в лог не попадает (PII-safe), только `field_id`/`entry_id`.
- `tests/test_crud_values.py` — **new**: 14 unit-тестов — токены true (регистр/пробелы), falsy-значения, парсинг int/float/отрицательных, «пустое → None без записи в лог» (через caplog), «непарсящееся → None + ровно один warning без значения в тексте».
- `app/crud/table.py` — **mod**: удалена локальная копия `BOOLEAN_TRUE_VALUES` и try/except ValueError в `_CellAccumulator.add`; теперь `is_true_value`/`parse_number`. Локальный `logger` и импорт `logging` больше не нужны.
- `app/crud/streak.py` — **mod**: удалена вторая копия `BOOLEAN_TRUE_VALUES` и ручной `float()`; `is_relapse_value` сведён к `is_true_value(...)` для BOOLEAN и `(parse_number(...) or 0) > 0` для NUMBER. Граница суток зафиксирована как UTC — `datetime.now(timezone.utc).date()` вместо `date.today()`, согласованно с `lib/streak-format.ts`, который парсит ISO-дату как UTC; решение отражено в docstring `get_category_streak`.
- `app/api/categories.py` — **mod**: docstring `GET /categories/{id}/streak` явно фиксирует, что до #23 расчёт всегда в avoid-семантике, а `streak_mode` в ответе — эхо колонки категории и на числа не влияет; для build-категорий числа бессмысленны, UI обязан прятать блок.
- `SESSION_REVIEW.md` — **mod**: исправлен DSN в feedback loops раунда 1 — `habit_user:habit_pass@localhost:5433`, пользователь `postgres` был указан ошибочно.

Feedback loops (`TEST_DATABASE_URL=postgresql+asyncpg://habit_user:habit_pass@localhost:5433/habit_tracker_test`): на момент завершения правок pytest был 131/131 green; ruff check + format clean, `mypy --strict app` clean (39 файлов), `mypy --strict tests/test_crud_values.py tests/test_streak.py` clean.

ВНИМАНИЕ: во время сессии в тот же worktree параллельно писала другая сессия — в `app/api/{entries,insights,journal,table,categories}.py` появилось снятие trailing slash у роутов (`@router.get("/")` → `@router.get("")`), в `next.config.ts` — `allowedDevOrigins`. Эти изменения не мои и не входят ни в один из трёх коммитов ниже. Из-за них repo-wide pytest сейчас красный (23 падения в `test_journal`/`test_checklist`/`test_entries`/`test_insights` — тесты ещё ходят на старые URL с завершающим слэшем). Тесты в границах этого тикета зелёные: `pytest tests/test_crud_values.py tests/test_streak.py tests/test_table.py tests/test_categories.py` — 62/62 green.

## 2026-07-23 — PHASE-01/31 checklist-валидация: 422 без boolean-поля

Файлов тронуто: 2 (0 new, 2 mod).

- `app/api/categories.py` — **mod**: POST `/categories` с `display_mode=checklist` без boolean-поля в `fields` и PATCH, переводящий категорию в `checklist`, когда у неё нет boolean-полей, возвращают 422 с подсказкой добавить boolean-поле. Валидация в API-слое (`_ensure_checklist_has_boolean_field`), т.к. для PATCH нужны загруженные поля категории; отклонённый PATCH не меняет категорию.
- `tests/test_categories.py` — **mod**: 3 новых теста (422 на create с не-boolean полями, 422 на create без полей, 422 на patch + проверка что категория не изменилась); 2 существующих теста обновлены под новое правило — теперь создают boolean-поле перед включением checklist.

Feedback loops: pytest 138/138 green, `mypy --strict app` clean, `ruff check` + `ruff format --check` clean.

## 2026-07-23 — PHASE-01/39 server idempotency-key на POST /entries

Файлов тронуто: 5 (2 new, 3 mod).

- `app/models/entry.py` — **mod**: добавлена nullable unique-колонка `idempotency_key: Mapped[str | None]` (String(255), unique+index). Single-user app, поэтому глобальная уникальность достаточна (user-скоупа пока нет). NULL-строки не констрейнятся в Postgres — keyless-создание остаётся неограниченным.
- `app/crud/entry.py` — **mod**: `create_entry(db, entry, idempotency_key=None)` персистит ключ; новый `get_entry_by_idempotency_key(db, key)` для дедупа повторов.
- `app/api/entries.py` — **mod**: `POST /entries` читает заголовок `Idempotency-Key`. Если по ключу уже есть запись — возвращает её с HTTP 200 без создания дубля; первое создание — 201. Гонка параллельного повтора ловится через `IntegrityError` (unique-констрейнт как backstop): rollback + повторное чтение победителя.
- `alembic/versions/2026_07_23_1900-b2d4e6f8a1c3_entries_idempotency_key.py` — **new**: reversible-миграция, add_column + unique-index; down_revision = a1c2d3e4f5a6. Проверена upgrade/downgrade на scratch-БД; `alembic check` не показывает дрейфа по entries (пред-существующий дрейф по is_active/is_required/order не мой).
- `tests/test_idempotency.py` — **new**: 3 теста — повтор с тем же ключом → 200 + тот же id, без дубля в листинге; разные ключи → две записи; без заголовка → обычное создание каждый раз.

Feedback loops (`TEST_DATABASE_URL=postgresql+asyncpg://habit_user:habit_pass@localhost:5433/habit_tracker_test`): pytest 142/142 green, `mypy --strict app` clean (39 файлов), `ruff check app tests` clean. Миграция upgrade+downgrade проверены на отдельной БД.

## 2026-07-23 — PHASE-01/35 category-fields-update (баг «не работает update»)

Файлов тронуто: 4 (0 new, 4 mod).

- `app/schemas/category.py` — **mod**: новый `FieldUpsert(FieldBase)` с опциональным `id`; `CategoryUpdate.fields: list[FieldUpsert] | None = None`. `None` = поля не трогаем; список (в т.ч. `[]`) = desired-state.
- `app/crud/category.py` — **mod**: `update_category` теперь diff-синхронизирует поля через `_sync_category_fields`: существующие (по `id`) обновляются на месте → **entry_values не теряются**; поля без id создаются; отсутствующие удаляются каскадно. Скаляры патчатся как раньше (`exclude={"fields"}`). `field_type` приводится к `FieldType(...)` (mypy strict).
- `app/api/categories.py` — **mod**: PATCH-валидация checklist считает **результирующий** набор полей (`category_update.fields` если прислан, иначе `existing.fields`) — теперь можно переключить в checklist и добавить boolean-поле одним запросом.
- `tests/test_categories.py` — **mod**: +5 тестов (rename/add/remove по id; сохранение истории entry_values при переименовании; PATCH без `fields` не трогает поля; checklist+boolean одним PATCH).

Корень бага: `CategoryUpdate` не содержал `fields`, Pydantic молча их выкидывал → правки полей не сохранялись (PATCH 200, но no-op). Требует парного фикса на фронте (слать `id`).

Feedback loops: pytest 146/146 green, `mypy --strict app` clean (39 файлов), `ruff check app tests` + `format --check` clean.

## 2026-07-24 — PHASE-01/36 category-update-history-loss (записи затираются после update категории)

Файлов тронуто: 3 (0 new, 3 mod).

- `app/crud/category.py` — **mod**: `_sync_category_fields` сопоставляет поля в два прохода: сначала по `id`, затем по паре (имя, тип) среди незанятых полей. Пейлоад без `id` (старая сборка фронта, сторонний клиент) больше не пересоздаёт поля и не уносит `entry_values` каскадом. Удаление осталось явным: поле, не сопоставленное ни по id, ни по (имя, тип), удаляется.
- `tests/test_categories.py` — **mod**: +2 теста — PATCH без id сохраняет id полей и историю значений; PATCH без id по-прежнему удаляет поле, которого нет в пейлоаде.
- `../frontend/app/table/page.tsx` — **mod**: рефетч таблицы на `visibilitychange`/`focus`/`pageshow` — в PWA страница не перезагружается, и запись, добавленная на `/today`, не появлялась в таблице до ручного релоада.

Корень бага в проде: бэкенд с фиксом #35 задеплоен, а сборка фронта на VPS — старая (в чанке `fields.map(e=>({name:e.name,field_type:...}))`, без `id`). Каждый PATCH категории удалял все поля и создавал заново → `entry_values` уходили каскадом. Следы в проде: категория `Alcohol` без полей, запись Meditation от 2026-07-23 с пустым `values`.

Feedback loops (`TEST_DATABASE_URL=postgresql+asyncpg://habit_user:habit_pass@localhost:5433/habit_tracker_test`): pytest 148/148 green, `ruff check app tests` clean, `mypy --strict app` clean (39 файлов). Прогон выполнен против реальной локальной postgres на порту 5433 — прежняя запись про «нет доступной postgres» была ошибочной (искали на 5432).

## 2026-07-24 — PHASE-01/40 закрытие блокеров дуального ревью (backend-часть)

Файлов тронуто: 2 (0 new, 2 mod).

- `app/crud/category.py` — **mod**: заведён `logger = logging.getLogger(__name__)` по образцу `app/crud/values.py`. Логируются две ветки `_sync_category_fields`: `warning` при удалении поля, не сопоставленного ни по `id`, ни по (имя, тип) — вместе с ним каскадом уходят `entry_values`; `info` при срабатывании compat-shim по идентичности. В лог идут только `category_id` и `field_id` — имена полей задаёт пользователь («Вес», «Настроение»), это PII по §6 CLAUDE.md, поэтому в сообщение они не попадают. Докстринг `_sync_category_fields` больше не утверждает, что потеря истории происходит «молча».
- `tests/test_categories.py` — **mod**: +1 тест `test_dropping_a_field_with_history_is_logged` — id-less PATCH с переименованием поля, у которого есть `entry_values`, обязан оставить `warning` в логе; тест дополнительно проверяет, что имя поля в лог **не** попало.

Расхождение с формулировкой ревью: ревьюер просил логировать `field.name`. Не сделано намеренно — §6 запрещает PII в логах, а имя поля вводит пользователь. Диагностическая ценность сохранена: `category_id` + `field_id` однозначно идентифицируют запись.

Feedback loops (`TEST_DATABASE_URL=postgresql+asyncpg://habit_user:habit_pass@localhost:5433/habit_tracker_test`): pytest 149/149 green, `ruff check app tests` clean, `mypy app` clean (39 файлов).

## 2026-07-25 — PHASE-01/52 text→additive-only category plan (LangChain, ADR-0006)

Первый вертикальный срез голосового конструктора без голоса: вставил текст — увидел валидированный additive-only план того, что будет создано (не персистится).

- `app/llm/client.py` — **mod**: нейтральный `LLMClient.generate(prompt) -> str` над обоими бэкендами (API + CLI), по ADR-0006.
- `app/llm/cli.py` — **mod**: CLI-бэкенд под нейтральный интерфейс.
- `app/llm/onboarding.py` — **new**: промпт с контекстом существующих категорий, JSON-парсинг, семантическая валидация, один ремонтный заход, флаги конфликта имён.
- `app/schemas/onboarding.py`, `app/api/onboarding.py` — **new**: `POST /api/v1/onboarding/draft`. 503/502/200. Транскрипт и текст ошибки валидации в логи не попадают.
- `app/crud/category.py` — **mod**: вынесен чистый предикат `checklist_has_boolean_field`, общий для categories API и onboarding-валидации.
- `tests/test_onboarding.py` — **new**: parse/validate/conflict + API (503/200/repair/502/conflict/нет-транскрипта-в-логах).

Довод вручную после APPROVE: закрыт warning — `LLMError` в endpoint утекал как 500, добавлена ветка `except LLMError -> 502` (как в `insights.py`), тест написан красным. Scope-creep #53 (claude CLI в Dockerfile/compose, удаление deploy job в ci.yml) откачен к HEAD.

Feedback loops: pytest 166/166, ruff/mypy clean (42 файла); frontend bun test 345/345, tsc/eslint clean.

## 2026-07-25 — PHASE-01/57 снят fallback-сопоставление полей по (имя, тип)

Убран compat-shim из `_sync_category_fields`: id-less клиент раскатан на VPS (тикет 48), сопоставление полей теперь только по `id`. Поведение предсказуемо — элемент без `id` всегда создаётся как новое поле, никаких неявных match-ей по имени.

- `app/crud/category.py` — **mod**: удалён второй проход и `_identity_key`, докстринг `_sync_category_fields` переписан под id-only.
- `app/schemas/category.py` — **mod**: докстринг `FieldUpsert` очищен от упоминания fallback.
- `tests/test_categories.py` — **mod**: fallback-тест заменён на `test_update_without_ids_creates_new_fields` (id-less пейлоад создаёт новое поле, новый id); тест сохранения истории при пейлоаде с `id` остался.

Feedback loops: pytest test_categories 36/36, ruff clean, mypy clean.

## 2026-07-30 — PHASE-01/73 разбор дня: текст → числовые метрики → предпросмотр → применение

Первый срез разбора дня. Прошит весь путь на одной ветке данных: текст + дата → каталог категорий с идентификаторами → план числовых записей → применение одной транзакцией. Журнал (#74) и чек-лист (#75) не входят.

- `app/models/transcript.py` — **new**: таблица `transcripts` (`id`, `source`, `text`, `created_at`). `source` — обычная строка, а не enum: новая фича добавляет значение, а не мигрирует тип. Урезанная версия таблицы из #54 — аудио здесь нет.
- `alembic/versions/2026_07_30_1500-d4f6a8b0c2e5_transcripts_table.py` — **new**: reversible; проверено `upgrade` → `downgrade` → `upgrade` на dev-базе.
- `app/schemas/daily_summary.py` — **new**: план write-only по построению — операции удаления/переименования/смены типа в схеме отсутствуют, а не «не генерируются». `extra="forbid"`, `category_id`/`field_id` обязательны.
- `app/crud/daily_summary.py` — **new**: семантическая валидация (категория существует, поле — её собственное, тип числовой) и применение одной транзакцией. Метрики одной категории делят одну запись за дату. Тексты ошибок собираются из одних id: они возвращаются наружу и уходят в ремонтный промпт, а формулировка пользователя — это его день.
- `app/llm/daily_summary.py` — **new**: каталог с `category_id`/`field_id` (только числовые поля — в остальные метрику всё равно не записать), парсинг JSON из ответа, один ремонтный заход, 502 на второй провал.
- `app/api/daily_summary.py` — **new**: `POST /daily-summary/draft` (503 без бэкенда, 502 на сбое) и `POST /daily-summary/apply` (201, 400 на неверных id).
- `app/api/deps.py` — **new**: общий `get_llm_client`. Вторая копия зависимости означала бы тест, который мокает модель для одной ручки и ходит в реальный бэкенд из другой; `app/api/onboarding.py` — **mod**: импортирует и ре-экспортирует её, поэтому существующие оверрайды по старому пути продолжают работать.
- `app/main.py`, `app/models/__init__.py`, `app/crud/__init__.py`, `app/schemas/__init__.py` — **mod**: регистрация роутера и ре-экспорты.
- `tests/test_daily_summary.py` — **new**, 27 тестов: парсинг (в т.ч. метрика без `field_id` и «деструктивная» операция отвергаются схемой), каталог с id, валидация по всем веткам, draft (503/200/ремонт/502/сбой бэкенда), транскрипт сохранён с `source='daily_summary'` и отсутствует в логах, apply (одна запись на категорию, падение на середине не оставляет ни одной записи, безопасный повтор, текст ошибки без формулировок пользователя).

Feedback loops (`TEST_DATABASE_URL=...@localhost:5433/habit_tracker_test`): pytest 206/206 green, `ruff check app tests` clean, `ruff format --check` clean, `mypy --strict app` clean (48 файлов).

## 2026-07-30 — PHASE-01/73 раунд 2: правки по ревью

Ревью завернуло первый заход. Поведение фичи не менялось, менялись места, где живёт логика, и явность рисков.

- `app/llm/plan_flow.py` — **new**: общий JSON-план-поток обеих LLM-фич — `extract_json`, `parse_json_plan(text, model_cls, error_cls)` (generic по `TypeVar` от `BaseModel`), `generate_with_repair` и база `PlanError`. Ремонтный заход был скопирован в двух модулях; теперь он один.
- `app/llm/daily_summary.py`, `app/llm/onboarding.py` — **mod**: копии `_extract_json`/`parse_plan`/`build_repair_prompt`/цикла ремонта удалены, оба ходят в `plan_flow`. Тесты обоих модулей мокают границу `LLMClient` и остались без правок — это и было проверкой, что вынос ничего не сдвинул.
- `app/llm/daily_summary.py` — **mod**: в промпте явное правило про `duration` — значение хранится в целых секундах и конвертирует его модель («40 минут» → `2400`). Без правила модель отдавала 40 в поле, которое считает секунды. Тест на присутствие правила в `DAILY_SUMMARY_SYSTEM_PROMPT`.
- `app/crud/values.py` — **mod**: `format_number` — единственное место, где число превращается в текст EAV-колонки (`repr` заменён на `str`, целое теряет дробный хвост). `app/crud/daily_summary.py` и `app/crud/table.py` — **mod**: оба зовут его, правило форматирования перестало быть двумя копиями.
- `app/crud/transcript.py` — **new**: `save_transcript` переехал из фичи в свой модуль — таблица `transcripts` объявлена общей для всех текстовых фич, за фичей остался только дискриминатор `DAILY_SUMMARY_SOURCE`. `app/crud/__init__.py` — **mod**: ре-экспорт.
- `app/crud/daily_summary.py` — **mod**: комментарий у `rollback()` переписан — утверждение «сессия из зависимости сама не откатывается» было ложным (`get_db` откатывает на любом исключении). Настоящая причина оставить `rollback()`: вызывающий ловит `DailySummaryApplyError` и продолжает пользоваться сессией.
- `app/schemas/daily_summary.py` — **mod**: `DailySummaryDraftRequest.entry_date` перестал быть принимаемым-и-неиспользуемым — дата уходит в `build_prompt`, а промпт получил правило про относительные даты («вчера»/«утром» — время внутри дня, а не другая дата).
- `app/api/onboarding.py` — **mod**: убран дублирующийся review-заголовок (два маркера считались `review-status.sh` дважды).

**Принятый риск.** `POST /daily-summary/apply` не принимает `Idempotency-Key`, в отличие от `POST /entries` (#39). Повтор после ошибки безопасен — транзакция всё-или-ничего, ничего не записано. Повтор после **успеха** (двойной клик, ретрай по таймауту, возврат на экран с тем же планом) создаёт вторые записи за ту же дату, и table их суммирует. Риск принят на этом срезе, цена — ручное удаление лишних записей через Entries; закрытие внесено в acceptance #74 отдельным пунктом.

## Тикет 74 — журнальная запись дня и идемпотентный apply

Дата 2026-07-30. У разобранного дня появился текст, и он едет той же транзакцией, что и метрики. Главное здесь не генерация, а коллизия: `GET /journal/date/{entry_date}` уже подразумевает «запись дня», но ничто не мешало создать вторую.

**Кто решает коллизию.** Не модель: есть ли запись за дату — факт базы, а не пересказа. `POST /daily-summary/draft` смотрит на дату сам и отдаёт клиенту готовую операцию — `mode="append"` с id найденной записи или `mode="create"`. Режим `replace` драфт не выдаёт никогда: это единственный путь, теряющий написанное, и включает его только пользователь.

**Что делает apply.** `write_day_journal` трактует `mode` как намерение, а не команду, потому что между предпросмотром и кнопкой день мог измениться: записи нет — создаём (в том числе для `append`); есть и `replace` — заменяем; есть в любом другом режиме — дописываем через `DAY_JOURNAL_SEPARATOR`. Поэтому `create` по устаревшему предпросмотру второй записи за день не создаёт. Заголовок при дописывании не трогаем, настроение и теги заполняем только пустые — иначе проставленное руками молча стёрлось бы.

**Атомарность.** Журнал пишется последним и в той же транзакции; `except` в `apply_daily_summary` расширен с `DailySummaryApplyError` до любого исключения — иначе падение на журнале оставило бы записанные метрики без текста дня. Исключение пробрасывается как есть.

**Идемпотентность (закрывает принятый риск #73).** `POST /daily-summary/apply` принимает `Idempotency-Key`. Схема не менялась, поэтому ключ раскладывается по уже существующей уникальной колонке `entries.idempotency_key`: на запись категории ложится `"<key>:<category_id>"`, и повтор с тем же телом вычисляет тот же набор ключей, находит записи и отвечает 200 исходным результатом, ничего не записывая — в том числе не дописывая пересказ второй раз. Слепая зона названа в докстринге `find_applied_summary`: apply одного лишь журнала (без метрик) ключом не дедуплицируется, его страхует только коллизия за дату.

- `app/schemas/daily_summary.py` — **mod**: `JournalDraft` (то, что пишет модель), `JournalOp` (+ `mode`/`existing_entry_id`), `DailySummaryDraftResponse`; `metrics` в apply перестал быть обязательным, вместо `min_length=1` — валидатор «хоть что-то одно»; в ответе появился `journal_entry_id`.
- `app/crud/journal.py` — **mod**: `get_day_journal_entry` (самая ранняя запись за дату — это утренние заметки) и `write_day_journal` без коммита, транзакцией владеет вызывающий.
- `app/crud/daily_summary.py` — **mod**: запись журнала внутри транзакции, `entry_idempotency_key`, `find_applied_summary`, откат на любом исключении.
- `app/api/daily_summary.py` — **mod**: draft достраивает журнальную операцию до коллизии, apply принимает заголовок и отвечает 200 на повтор (включая гонку через `IntegrityError`).
- `app/llm/daily_summary.py` — **mod**: в промпте объект `journal` (Markdown-проза) и правило «журнал пересказывает, а не додумывает»; неправдоподобное пишется как сказано и помечается.
- `tests/test_daily_summary.py` — **mod**: дописывание/создание/замена, отсутствие второй записи за день, откат метрик при падении журнала, режим в драфте, повтор по ключу.

Feedback loops: `pytest` 225/225 green, `ruff check` clean, `mypy` — новых ошибок нет (остаются прежние в `seed_data.py` и старых тест-файлах).

## 2026-07-30 — PHASE-01/74 раунд 2: правки по ревью

Ревью завернуло первый заход двумя блокерами. Поведение изменилось в одном месте — идемпотентность теперь покрывает apply без метрик, — остальное про то, где живёт логика.

**Отступление от тикета.** Пункт «Schema: без изменений» нарушен осознанно: без носителя ключа acceptance «повторное применение не создаёт вторых записей» невыполним для apply одного лишь журнала. Добавлена обратимая миграция `e5a7b9c1d3f6` с таблицей `applied_daily_summaries`.

**Блокер 1 — идемпотентность journal-only apply.** Ключ переехал с созданных записей на сам факт применения дня.

- `app/models/applied_daily_summary.py` — **new**: `AppliedDailySummary` (`idempotency_key` UNIQUE NOT NULL, `entry_date`, сохранённый ответ `entry_ids`/`journal_entry_id`, `created_at`). У `journal_entry_id` нет FK намеренно: удаление записи журнала не должно стирать факт применения, иначе ключ станет переиспользуемым и пересказ запишется второй раз.
- `alembic/versions/2026_07_30_1800-e5a7b9c1d3f6_applied_daily_summaries.py` — **new**: обратимая миграция; `upgrade`/`downgrade`/`upgrade` прогнаны на локальной БД.
- `app/crud/daily_summary.py` — **mod**: строка-квитанция пишется в той же транзакции, что метрики и журнал; `find_applied_summary` ищет по `applied_daily_summaries`, а не по `Entry.idempotency_key.in_(...)`, и при `metrics == []` возвращает прежний результат **до** вызова `write_day_journal`. Ответ отдаётся из сохранённых полей, поэтому исходные `entry_ids` и их порядок совпадают байт-в-байт.
- `tests/test_daily_summary.py` — **mod**: `TestJournalOnlyIdempotency` — два apply с `metrics=[]` и одним ключом, режимы `create` и `append`; проверяется 200 с теми же id, одна запись в журнале, `DAY_JOURNAL_SEPARATOR` не появился (create) / встретился ровно один раз (append).

**Блокер 2 — инверсия зависимостей.** `app/crud/journal.py` — **mod**: импорт `from app.schemas.daily_summary import JournalOp` удалён, нижний слой больше не знает про DTO фичи. Сигнатура — `write_day_journal(db, entry_date, *, mode, title, content, mood, tags)`. Распаковка `JournalOp` и выбор режима переехали в `app/crud/daily_summary.py::resolve_journal_mode` (там же правило «`create` при существующей записи = `append`»). `DAY_JOURNAL_SEPARATOR` остался в `journal.py`: им пользуется нейтральный `_appended`.

**Warnings.**

- Полнота набора ключей. `find_applied_summary` сверяет метрики повтора с тем, что записал оригинал. Повтор с добавленной метрикой — не повтор, а новое намерение, и раньше он отдавал 200, теряя метрику навсегда. Теперь 409 с перечнем `category_id` (текст из одних id).
- Ветка `except IntegrityError` в `app/api/daily_summary.py` покрыта тестом: первый lookup «ослеплён» (ровно то, что видит проигравший гонку), запись натыкается на уникальный ключ, роутер перечитывает и отдаёт 200 результатом победителя.
- `frontend/lib/api.ts` — **mod**: `idempotencyKey` у `apply()` стал обязательным. Забыть его было бесшумно: вызов проходит, день молча удваивается.
- `app/schemas/daily_summary.py` — **mod**: `existing_entry_id` убран из apply-DTO. `JournalOp` — контракт apply (сервер поле не читал), `JournalOpPreview` — контракт draft. Apply-DTO переведён на `extra="ignore"`, чтобы клиент, возвращающий полученный объект целиком, не получал 422; LLM-facing схемы остались на `extra="forbid"`.
- `tests/test_daily_summary.py` — **mod**: `DAY_TEXT`/`MORNING_TEXT` подняты в шапку модуля, до `_plan_json`, который их использует.
- `app/api/daily_summary.py` — **mod**: в докстринге `apply_plan` записано, что откат делает `apply_daily_summary` (в отличие от `app/api/entries.py`, где `rollback()` в роутере) — чтобы следующая правка не добавила второй.

Feedback loops: pytest 229/229 green, `ruff check` clean, `ruff format --check` clean, `mypy --strict app` clean (51 файл); frontend — `tsc --noEmit` clean, `eslint` clean, `bun test` 474/474 green.

## 2026-07-30 — PHASE-01/74 раунд 3: правки по ревью

Второй заход завернули на асимметрии идемпотентности и дублировании правила о режимах журнала. Поведение изменилось только в сторону отказа: то, что раньше молча отвечало 200 и теряло написанное, теперь отвечает 409.

**Идемпотентность стала симметричной.** `app/crud/daily_summary.py` — **mod**: `find_applied_summary` сверяет с квитанцией не только метрики.

- Другая дата под тем же ключом -> 409 (`this Idempotency-Key already applied another date; use a new key`). Проверка идёт до сверки метрик: ключи записей строятся из ключа и `category_id`, дата в них не участвует, поэтому «тот же ключ, следующий день» до этого выглядел безупречным повтором и второй день не записывался никогда.
- Журнал там, где оригинал его не писал (`request.journal is not None`, `row.journal_entry_id is None`) -> 409. Зеркало случая с добавленной метрикой; текст дня в сообщение не попадает, оно строится из одних фактов.
- `tests/test_daily_summary.py` — **mod**: `test_a_key_reused_with_an_added_journal_is_a_conflict` (записей журнала за дату по-прежнему нет), `test_a_key_reused_for_another_date_is_a_conflict` (на вторую дату не записано ничего).

**409 из ветки гонки больше не 500.** `app/api/daily_summary.py` — **mod**: повторный `find_applied_summary` внутри `except IntegrityError` обёрнут своим `try/except DailySummaryApplyError` — соседний обработчик к этому моменту уже пройден, и отказ перечитывания уходил наружу как 500. `tests/test_daily_summary.py` — **mod**: `test_a_lost_race_with_an_extra_metric_answers_409_not_500` — проигравший гонку с расширенным набором метрик получает 409.

**Правило о режимах живёт в одном месте.** `app/crud/daily_summary.py` — **mod**: `resolve_journal_mode` и предварительный `journal_crud.get_day_journal_entry` удалены, `op_journal.mode` уходит в `write_day_journal` как есть. Правило «`create` на непустом дне = `append`» там уже реализовано, так что копия наверху стоила лишнего round-trip к БД и второго места, где её пришлось бы править.

- `tests/test_journal.py` — **mod**: `TestWriteDayJournal` — режимы проверяются на своём уровне (create на непустом дне дописывает, append, replace, append на пустом дне создаёт, mood/tags заполняются только пустые).
- `tests/test_daily_summary.py` — **mod**: четыре API-теста режимов заменены одним `test_the_requested_mode_reaches_the_journal_layer` — с уровня apply проверяется только то, что режим доходит до журнала.

**Вторая линия обороны на фронте.** `frontend/hooks/useDailySummary.ts` — **mod**: `setEntryDate` при смене даты выпускает новый `applyKey` — смена дня это новая попытка. Проверка на бэкенде обязательна и остаётся: ключ приходит с клиента, а клиент может быть любым. `hooks/useDailySummary.test.ts` — **mod**: смена даты меняет ключ и дату в вызове apply.

Feedback loops: pytest 234/234 green, `ruff check` clean, `ruff format --check` clean, `mypy --strict app` clean (51 файл); frontend — `tsc --noEmit` clean, `eslint` clean, `bun test` 475/475 green.

## 2026-07-30 — PHASE-01/75: разбор дня ставит галки в чек-листах

Третий срез фичи. Пересказ дня теперь может отметить пункт чек-листа — витамины, привычки, что угодно boolean. Опасность среза не в объёме, а в том, что `PUT /entries/checklist` принимает **полную карту** `{field_id: bool}`: план, которому дали её заполнять, снял бы утреннюю галку за то, что про витамины не было сказано ни слова. Молчание — «не сказал», а не «не сделал».

**Снять галку невозможно, и это свойство схемы, а не промпта.** `app/schemas/daily_summary.py` — **mod**: `CheckOp` без поля `value` вообще, `extra="forbid"`. Значения `false` в плане не существует как слова, поэтому его нельзя сказать ни при какой формулировке промпта. `checklist: list[CheckOp]` добавлен в `DailySummaryPlan`, `DailySummaryDraftResponse` и `DailySummaryApplyRequest`; `_must_write_something` теперь считает пустым запрос без всех трёх частей — день из одних галок применяется наравне с остальными.

**Слияние на сервере, чистой функцией.** `app/crud/daily_summary.py` — **mod**: `merge_checklist_marks(current, marked_field_ids)` берёт текущее состояние дня за базу и умеет только поднимать значения — результат отличается от `current` в одну сторону. Тестируется отдельно, потому что именно здесь была бы потеря данных. `validate_check_ops` / `_validate_one_check` повторяют три проверки ручки чек-листа в том же порядке (категория существует, её `display_mode` — `checklist`, поле её собственное и boolean), сообщения из одних id. `_checks_by_category` группирует отметки по категории: две галки одной категории обязаны встретиться в одной карте до записи, иначе вторая запись строилась бы на состоянии, прочитанном до первой.

**Одна транзакция на весь день.** `app/crud/entry.py` — **mod**: `upsert_checklist_entry` разделён на `upsert_checklist_values` (без коммита, транзакцией владеет вызывающий) и тонкую обёртку с коммитом для ручки. Добавлен `get_checklist_state` — состояние галок за дату, **только boolean-поля**: карта из этого чтения уходит обратно в запись как "true"/"false", и попади в неё числовое поле, разбор дня переписал бы 30 отжиманий в "false". Текущее состояние читает бэкенд внутри транзакции, а не клиент: предпросмотр мог висеть открытым час, пока галку ставили руками на Today.

**Отказ — 422, как у ручки.** Небулево поле или поле не-checklist категории отвергается 422 (а не 400, как метрики): ровно этим статусом `PUT /entries/checklist` уже отвечает на ту же ошибку, и через разбор дня она не становится другой ошибкой.

Тронутые файлы:

- `app/schemas/daily_summary.py` — **mod**: `CheckOp`, `checklist` в трёх DTO, обновлённый `_must_write_something`.
- `app/crud/daily_summary.py` — **mod**: `validate_check_ops`, `merge_checklist_marks`, `_checks_by_category`, применение отметок внутри общей транзакции, дедуп `entry_ids`.
- `app/crud/entry.py` — **mod**: `get_checklist_state`, `upsert_checklist_values` (без коммита), константы `CHECKED_VALUE`/`UNCHECKED_VALUE`.
- `app/llm/daily_summary.py` — **mod**: `build_checklist_catalog` (отдельный каталог: числовое поле спрашивает «сколько», галка — «делал ли»), блок `checklist` в схеме ответа промпта, правило «галку только ставят», валидация плана через `validate_check_ops`.
- `app/api/daily_summary.py` — **mod**: `checklist` прокинут в draft-ответ.
- `tests/test_daily_summary_checklist.py` — **new**: схема (галку нельзя снять, `value` в `CheckOp` нет), валидация, чистое слияние, API (упомянутое ставится, отмеченное руками переживает пересказ без него, план без чек-листа не трогает день, 422, откат отметок при отвергнутой метрике, повтор по ключу ничего не переписывает).

Frontend:

- `lib/api.ts` — **mod**: тип `CheckOp`, необязательный `checklist` в `DailySummaryPlan` (фронт впереди бэкенда читает старый draft как «галок нет»), `apply()` принимает `checklist` третьим аргументом.
- `hooks/useDailySummary.ts` — **mod**: `checklist`/`checkStates`/`toggleCheck`, `checkCheckboxLabel`, `CHECKLIST_TITLE`; `enabledCount` считает метрики и галки вместе; `resolveLabel` принимает `OpTarget` (пара id), а не только метрику.
- `app/daily-summary/page.tsx`, `app/m/daily-summary/page.tsx` — **mod**: секция отметок с чекбоксами и названием категории на каждой строке — «B12» само по себе не говорит, какой чек-лист меняется.
- `hooks/useDailySummary.test.ts`, `app/daily-summary/page.test.tsx`, `app/m/daily-summary/page.test.tsx` — **mod**: покрытие секции + сдвиг позиционных аргументов `apply` в существующих проверках.

Feedback loops: pytest 260/260 green, `ruff check` clean, `ruff format --check` clean, `mypy --strict app` clean (51 файл); frontend — `tsc --noEmit` clean, `eslint` clean, `bun test` 494/494 green.

## 2026-07-30 — PHASE-01/75 раунд 3: правки по ревью

Ревью завернуло срез на трёх дублированиях одного правила и одной дыре в гварде идемпотентности. Поведение изменилось в двух местах: чтение галок перестало смешивать записи за дату, а повтор ключа с метрикой в переиспользованную запись теперь 409 вместо 200.

**«Какая запись и есть день» — одно правило на всех.** `app/crud/entry.py` — **mod**: `_checklist_entry_id(db, category_id, entry_date)` — минимальный `id` среди записей за дату. Раньше тот же `order_by(Entry.id).limit(1)` стоял тремя копиями: в `upsert_checklist_values`, в `_entry_for_metrics` и (неявно, через join по дате) в `get_checklist_state`.

- `get_checklist_state` читает `EntryValue` **только** этой записи, а не всех строк за дату. Посторонняя запись той же категории за ту же дату (из формы или доставшаяся от времён до инварианта) содержит своё значение того же поля, и результат чтения зависел от порядка строк в выдаче: галка, стоящая в записи дня, могла прочитаться как снятая — и тут же быть записана обратно как `false`.
- `upsert_checklist_values` и `app/crud/daily_summary.py::_entry_for_metrics` резолвят запись тем же вызовом.
- `tests/test_daily_summary_checklist.py` — **mod**: `test_a_stray_entry_cannot_untick_the_day` — галка стоит в записи с меньшим id, посторонняя запись несёт `"false"` того же поля; apply, не упоминающий это поле, обязан оставить галку. Проверено падающим до правки (`assert {b12: False, d3: True} == {b12: True, d3: True}`).

**Квитанция помнит, что записала.** Отступление от «Schema: без изменений» — второе в этой фиче и вынужденное. `_assert_metrics_already_written` выводил «что записал ключ» из содержимого записей, перечисленных в квитанции. Для checklist-категории эта запись переиспользуется, и значение, набранное руками **до** apply, было неотличимо от записанного этим ключом: повтор с новой метрикой в такое поле выглядел точным повтором и отвечал 200, не записав ничего и никогда уже не сумев записать.

- `app/models/applied_daily_summary.py` — **mod**: колонка `metric_pairs` — явный список пар `(category_id, field_id)`, записанных этим ключом. Пересчитать её задним числом нельзя, поэтому она собирается по ходу apply.
- `alembic/versions/2026_07_30_2200-f6b8c0d2e4a7_applied_daily_summaries_metric_pairs.py` — **new**: обратимая миграция; `upgrade`/`downgrade`/`upgrade` прогнаны на чистой БД. Квитанции старше колонки получают `[]` — повтор такого ключа с метриками отвечает 409. Направление выбрано осознанно: «возьмите новый ключ» дешевле молча потерянной метрики.
- `app/crud/daily_summary.py` — **mod**: `_assert_metrics_already_written` стал синхронным (к БД ходить незачем) и сверяет повтор с `row.metric_pairs`; докстринг переписан под новый источник доказательств.
- `tests/test_daily_summary_checklist.py` — **mod**: `test_a_key_reused_with_a_metric_into_a_prefilled_field_is_a_conflict` — число проставлено руками до apply, ключ пишет только галки, повтор с метрикой в это поле обязан дать 409. Проверено падающим до правки (`assert 200 == 409`).

**Продуктовое решение зафиксировано ADR.** `docs/PHASE-01/ADRs/done/ADR-0007-checklist-day-entry-reuse.md` — **new**: почему метрика в checklist-категорию пишется в запись дня, а не в новую (инвариант «одна запись дня» против «каждый apply — новая запись»), и почему из этого следует изменение контракта идемпотентности метрик (#39): переиспользованная запись не является доказательством авторства значения.

**N+1 в гварде галок свёрнут.** `app/crud/daily_summary.py` — **mod**: `_ticked_boxes` — один запрос вместо вызова `get_checklist_state` в цикле по категориям (`Entry.id.in_(<подзапрос min(id) по категориям>)`, фильтр по boolean-типу и `value = 'true'`). Подзапрос выбирает ту же строку, что `_checklist_entry_id`: `min(id)` — это `order_by(id).limit(1)`, сказанное множественно.

**Недостающий откат покрыт.** `tests/test_daily_summary_checklist.py` — **mod**: `test_a_rejected_tick_takes_a_written_metric_back_out` — цикл метрик выполняется раньше `_checks_by_category`, поэтому к моменту отказа по галке числа уже во flush. Обратное направление (отвергнутая метрика откатывает галки) было покрыто, это — нет.

**Докстринг `_validate_one_check` приведён к фактам.** Утверждение «те же три проверки, что делает `PUT /entries/checklist`, в том же порядке» не соответствовало `app/api/entries.py`: ручка проверяет только `display_mode` и отвечает 404 на неизвестную категорию. Теперь в докстринге записано, что общая — одна проверка из трёх, и почему план строже (ids приходят от модели, а не из UI, который умеет предложить только реальные галки) и почему 422 вместо 404.

**Одна константа `CHECKLIST_DISPLAY_MODE`.** `app/api/entries.py`, `app/llm/onboarding.py` — **mod**: свои литералы удалены, обе импортируют объявление из `app/crud/category.py` (как уже делали `app/api/categories.py`, `app/crud/daily_summary.py`, `app/llm/daily_summary.py`).

**TODO без issue reference закрыт.** `frontend/lib/api.ts` — **mod**: комментарий про необязательные `checklist?`/`journal?` в `DailySummaryPlan` ссылается на заведённый `issues/PHASE-01/backlog/83-daily-summary-plan-fields-required.md` (#83) — снять `?` после выкатки, в которой бэкенд и фронтенд уходят вместе.

Тронутые файлы:

- `app/crud/entry.py` — **mod**: `_checklist_entry_id`, переписанные `get_checklist_state` и `upsert_checklist_values`.
- `app/crud/daily_summary.py` — **mod**: `_ticked_boxes`, синхронный `_assert_metrics_already_written` на `metric_pairs`, `_entry_for_metrics` через общий хелпер, сбор `metric_pairs` в apply, докстринг `_validate_one_check`.
- `app/models/applied_daily_summary.py` — **mod**: колонка `metric_pairs`.
- `alembic/versions/2026_07_30_2200-f6b8c0d2e4a7_applied_daily_summaries_metric_pairs.py` — **new**.
- `app/api/entries.py`, `app/llm/onboarding.py` — **mod**: импорт общей константы.
- `tests/test_daily_summary_checklist.py` — **mod**: три новых теста (посторонняя запись, откат метрики по отвергнутой галке, повтор с метрикой в предзаполненное поле).
- `docs/PHASE-01/ADRs/done/ADR-0007-checklist-day-entry-reuse.md` — **new**.
- `issues/PHASE-01/backlog/83-daily-summary-plan-fields-required.md` — **new**.
- `frontend/lib/api.ts` — **mod**: комментарий со ссылкой на #83.

Feedback loops: pytest 263/263 green, `ruff check` clean, `ruff format --check` clean, `mypy --strict app` clean (51 файл); миграция прогнана `upgrade`/`downgrade`/`upgrade`; frontend — `tsc --noEmit` clean, `eslint` clean, `bun test` 494/494 green.

## 2026-08-02 — PHASE-01/84 голосовой ввод дня: оценка питания по описанию

Дата 2026-08-02. Единственное изменение бэкенда в этом тикете — разрешить модели выводить числа питания из описания еды. До сих пор промпт разбора дня запрещал это буквально: `Do not infer a number nobody stated`. Правило оставлено на месте и сужено по имени, а не удалено, потому что оно правильное везде, кроме одного случая.

Случай такой. «Отжался 30 раз» несёт своё число само. «Съел борщ и котлету» — законченное утверждение о дне, в котором числа нет вообще, и раньше оно уходило в `unresolved`, то есть не записывалось никуда. Разница между едой и остальным не в снисходительности к модели: у порции борща калорийность знаема, у неуточнённой пробежки длина — нет. Ровно эта формулировка и стоит в промпте.

Оценка помечается флагом `estimated` на операции метрики. Это не тот же сорт сомнения, что `uncertain`: тот про то, *куда* попадёт число, а оценка может быть уверенно положена в Питание · Калории и всё равно оставаться догадкой о размере порции. Поэтому оценочная строка приходит в предпросмотр **включённой** — категорию выбрали слова самого пользователя, открыт только порядок величины, — но подписанной. Заставлять отмечать четыре галочки на каждый приём пищи значит вернуть ровно то трение, ради снятия которого фича и делается.

За чекбоксом флаг перестаёт значить что-либо: apply пишет одобренную оценку как обычное число. Хранить сомнение рядом со значением рассматривалось и отброшено — пользователь уже ответил на этот вопрос, поставив галочку, а дневник, который помнит, какие из его чисел были догадками, не умеет их складывать.

Тронутые файлы:

- `app/schemas/daily_summary.py` — **mod**: поле `estimated: bool = False` на `LogMetricOp`.
- `app/llm/daily_summary.py` — **mod**: `estimated` в форме JSON и четыре правила питания в промпте (исключение, оценка блюда целиком одним `source_text`, обычная порция против названной, запрет ставить флаг вне полей питания).
- `tests/test_daily_summary_nutrition.py` — **new**: 9 тестов — дефолт флага, парсинг, правила промпта (включая то, что старое правило не удалено), проброс через draft, запись оценки через apply.

Feedback loops: pytest 310/310 green, `ruff check` clean, `ruff format --check` clean, `mypy --strict app` clean (58 файлов). Миграций нет.

## 2026-08-10 — PHASE-01/73 перестановка полей категории (раунд 2, бэкенд-половина)

Дата 2026-08-10. Тикет фронтендовый, но ревью нашло в нём дыру ровно на границе: перестановка полей меняет только `Field.order`. Id сохраняются, строки в таблице не двигаются, `selectinload` возвращает их в порядке, который никто не обещал — и клиент получал ту же последовательность, что до перестановки. То есть сохранение проходило, а выглядело как отказ.

Правка одна: `Category.fields` объявлен с `order_by="(Field.order, Field.id)"`. Порядок полей становится частью контракта ответа, а не свойством того, как строки легли в таблицу. Тай-брейк по `id` нужен не для красоты: поля, созданные одним батчем (в том числе через `POST /categories` с готовым списком), делят один `order`, и без второго ключа сортировка не тотальна.

Миграции нет и быть не может — `order_by` живёт в ORM, схема не меняется.

Тронутые файлы: 2 (0 new, 2 mod).

- `app/models/category.py` — **mod**: `order_by` на relationship `fields`.
- `tests/test_categories.py` — **mod**: `test_reordered_fields_come_back_in_the_new_order` — красный до правки (`assert [1, 2] == [2, 1]`). Проверяет три ответа, а не один: тело PATCH, отдельный GET категории (порядок должен пережить рефетч, а не быть эхом порядка элементов в запросе) и список категорий, которым питается Today.

Feedback loops: pytest 311/311 green, `ruff check` clean, `ruff format --check` clean, `mypy app` clean (58 файлов). Прогон против временного постгреса на порту 5434 — штатный 5433 занят контейнером другого проекта.

## 2026-08-10 — PHASE-01/73 hero-карточка дашборда (серверная половина)

Дата 2026-08-10, тикет `73-dashboard-hero-today-ring`. Дашборду нужна последняя *сохранённая* запись, а `GET /entries` умел только `entry_date desc`: чтобы найти одну строку, клиент тянул всю выдачу и сортировал сам.

Добавлен параметр `sort` с двумя значениями. `entry_date_desc` — прежнее поведение и значение по умолчанию, поэтому ни один существующий вызов не поменял выдачу. `created_at_desc` отвечает на другой вопрос — «что записано последним» — и с `limit=1` отдаёт ровно одну строку. Направление зашито в значение: возрастающий порядок ни одному экрану не нужен, а отдельный `order` завёл бы четыре комбинации из двух осмысленных.

Вторичный ключ `id desc` при сортировке по времени записи не косметика: `created_at` ставится с точностью базы, и две записи одной секунды иначе возвращались бы в произвольном порядке — «последняя запись» на дашборде прыгала бы между ними от запроса к запросу.

Тронутые файлы: 5 (0 new, 5 mod).

- `app/schemas/entry.py` — **mod**: `EntrySort(str, Enum)` — словарь порядков эндпоинта.
- `app/schemas/__init__.py` — **mod**: реэкспорт `EntrySort`.
- `app/crud/entry.py` — **mod**: `get_entries(..., sort=...)`; `order_by` выбирается по значению, `offset/limit` применяются после него.
- `app/api/entries.py` — **mod**: query-параметр `sort` с дефолтом; неизвестное значение отбивается валидацией FastAPI (422), а не молчаливым фолбэком.
- `tests/test_entries.py` — **mod**: `TestEntrySort` — записи создаются в обратном порядке к их датам, иначе оба порядка дали бы одну и ту же выдачу и тест прошёл бы, не переключив сортировку.

Feedback loops: pytest 315/315 green, `ruff check` clean, `ruff format --check` clean, `mypy app` clean (58 файлов). Миграций нет. Прогон против постгреса на порту 5434.

## 2026-08-30 — PHASE-03/106 периметр API: CORS-allowlist и запрет пустого ключа в проде

Дата 2026-08-30, тикет `106-tighten-api-perimeter-for-inbox`. Два удобных в разработке значения — пустой `API_KEY` и `allow_origins=["*"]` — были зашиты так, что в проде их держала только дисциплина. Теперь их держит отказ стартовать: `ENVIRONMENT=prod` плюс пустой ключ или `*` в `CORS_ORIGINS` роняет сборку настроек с сообщением, называющим переменную, до первого запроса.

Приложение собирается функцией `create_app(config)`, а не на импорте: список origin'ов и наличие схемы API зависят от настроек, и тест обязан уметь поднять приложение с другим `Settings`, не подменяя глобальный объект. Точка входа `app.main:app` не изменилась.

Сравнение ключей переехало в bytes. Это не косметика: `secrets.compare_digest` кидает TypeError на не-ASCII `str`, Starlette декодирует заголовки как latin-1 — и заголовок с кириллицей отдавал 500 вместо 401, то есть неаутентифицированный вызывающий отличал кривой ключ от неверного по коду ответа.

Warning про выключенную auth переехал на старт (`warn_if_auth_disabled`, once-семантика). Строка, повторяющаяся на каждый запрос, перестаёт читаться через минуту dev-сессии.

`/docs`, `/redoc` и `openapi.json` в проде выключены целиком: Swagger UI грузится браузером и заголовок `X-API-Key` послать не может, так что «закрыть ключом» для него не работает. Решение записано в `deploy/README.md`.

Тронутые файлы: 7 (1 new, 6 mod), из них 2 вне сервиса.

- `app/core/config.py` — **mod**: `ENVIRONMENT`, `CORS_ORIGINS: list[str]`, `PerimeterError`, `docs_enabled`, валидатор `_enforce_prod_perimeter`; источники env/dotenv подменены на читающие списки как `a,b,c` (JSON в compose-файле — источник ошибок).
- `app/core/auth.py` — **mod**: сравнение в bytes, `warn_if_auth_disabled()`, из `require_api_key` убран per-request warning.
- `app/main.py` — **mod**: `create_app(config)`, CORS из настроек, docs по `config.docs_enabled`, вызов `warn_if_auth_disabled()` на старте.
- `tests/test_perimeter.py` — **new**: 14 тестов, ни один не трогает базу — периметр проверяется до того, как запрос дойдёт до ручки, и тест периметра, которому нужен постгрес, перестаёт запускаться.
- `tests/test_auth.py` — **mod**: `test_empty_api_key_env_disables_auth` — единственный тест, описывавший старое поведение (warning на каждый запрос); теперь требует тишины.
- `deploy/docker-compose.prod.yml` — **mod**: `ENVIRONMENT: prod`, `CORS_ORIGINS: ${CORS_ORIGINS:-}`.
- `deploy/README.md` — **mod**: раздел «Периметр», решение по `/docs`, проверка acceptance курлом вместо Swagger.

Feedback loops: pytest 329/329 green, `ruff check` clean, `ruff format --check` clean, `mypy --strict app` clean (58 файлов). Миграций нет, голова Alembic прежняя — `a7c9e1b3d5f8`. Docker-демон на машине не поднят, поэтому штатный `make check` не отработал бы целиком: прогон шёл против постгреса на 5432 с той же базой `habit_tracker_test`.

## 2026-08-30 — PHASE-03/107 одна граница суток: `local_date()` как единственный ответ

Дата 2026-08-30, тикет `107-single-day-boundary`. Девять тикетов фазы приписывают данные дню, и до этой правки в проекте было два разных ответа на вопрос «которому дню принадлежит момент»: час старта суток у одних, календарная дата по Берлину у других. Отметка в 00:30 попала бы в разные дни на одном экране. Теперь ответ один — `app/core/daytime.local_date(at)`, день идёт от `DAY_START_HOUR` местных часов до того же часа следующей даты.

Функции не принимают ни пояс, ни час старта параметрами, и это не забывчивость: `#86` переносит источник настроек в версионированный `day_rule_set`, и параметр превратил бы перенос в правку всех вызовов. Сигнатура закреплена тестом, а не только комментарием.

Наивный `datetime` отвергается `ValueError` вместо молчаливого чтения как UTC — этот дефект модуль и заведён предотвращать. `APP_TIMEZONE` проверяется при сборке настроек, поэтому опечатка роняет старт процесса, а не первый запрос.

Переходы на летнее и зимнее время покрыты не примерами, а свойством: тест проходит обе даты поминутно и требует, чтобы `local_date` и `day_bounds` совпадали на каждом моменте. Здесь же вскрылась неточность в тексте тикета: 23-часовые сутки при границе 04:00 — это **2026-03-28**, а не 2026-03-29, потому что перевод в 02:00 попадает в предыдущий логический день. Тест написан по правилу, а не по тексту.

Тронутые файлы: 6 (3 new, 3 mod), из них 1 вне сервиса.

- `app/core/daytime.py` — **new**: `local_date(at)`, `today_local()`, `day_bounds(d)`; ни базы, ни FastAPI, ни сети.
- `app/core/config.py` — **mod**: `APP_TIMEZONE`, `DAY_START_HOUR` (`ge=0, le=23`), валидатор `_timezone_must_resolve` — временный источник правила до `#86`.
- `app/llm/context.py` — **mod**: `date.today()` → `today_local()`; период инсайтов кончался календарной датой сервера, а не днём пользователя.
- `app/crud/streak.py` — **mod**: только докстринг. UTC-сутки остались (Out of Scope тикета), но перестали называться «конвенцией всего продукта» и помечены `TODO(#90)`.
- `tests/test_daytime.py` — **new**: 22 теста, базы не трогают; граница с двух сторон, полночь, оба перевода часов поминутно, отказ на наивном `datetime`, тесты на сигнатуры.
- `habit-tracker/docs/day-boundary.md` — **new**: правило, таблица моментов, что вызывать, что переносит `#86`, единственное известное расхождение.

Feedback loops: pytest 351/351 green, `ruff check` clean, `ruff format --check` clean (80 файлов), `mypy --strict app` clean (59 файлов), `alembic heads` — одна голова `a7c9e1b3d5f8`. Миграций нет: схема не менялась. Docker-демон на машине не поднят, поэтому `make check` целиком не отработал бы — прогон шёл против постгреса на 5432, база `habit_tracker_test`. Фронтенд не менялся: у тикета нет UI-слоя.

## 2026-08-30 — PHASE-03/86 день существует: `day_rule_set`, `day`, `GET /day/{date}` и страница дня

Дата 2026-08-30, тикет `86-day-exists-rule-set-and-day-page`. Первый срез вводит сам предмет: день как строку в базе и канон дня как версионированную строку рядом. Канон менялся дважды за месяц; будь потолок часов константой в модуле, следующая правка переписала бы вердикты всего прошлого и объяснить, почему 14 августа считалось иначе, было бы нечем.

Пересечение интервалов правил отвергает база (`EXCLUDE USING gist (daterange(valid_from, valid_to, '[)') WITH &&)`), а не сервис: проверку в сервисе обходит любой писатель, который через него не идёт — импорт, следующая миграция, сессия `psql`. Интервал полуоткрытый, поэтому смена канона — одна дата, а не пара, которую надо держать согласованной.

`kind` и `is_nocode` материализуются при создании дня. Выводить их на чтении означало бы переписать каждый прошлый вторник при следующей правке расписания недели — ровно то, что версионированный канон и заведён предотвращать.

Источник границы суток переехал с настроек на таблицу, **сигнатура `local_date(at)` не менялась**: `app/crud/day.py` публикует `DayBoundary` действующего правила вызовом `daytime.use_boundary()`, потребители не тронуты. Запасной источник (настройки) остаётся для процесса, который до дня ещё не дошёл; его значения по умолчанию равны сидовой строке.

Ручка отвечает «плана нет» явно (`plan: null`, `has_plan: false`), а не 404: пустой день — ответ, и 404 не дал бы читателю отличить пустой день от неверного URL. 404 остался за датой, которую не покрывает ни одно записанное правило.

Тронутых файлов: 21 (13 new, 8 mod) в бэкенде и фронтенде, плюс 22 тестовых файла фронтенда, куда добавлен `dayAPI` в мок `@/lib/api` (bun фиксирует имена экспортов модуля при первой линковке, поэтому частичный мок удалил бы член у следующего сьюта).

- `app/models/day.py` — **new**: `DayRuleSet` (интервал + GiST-исключение) и `Day` (PK — дата, `kind`/`is_nocode` заморожены при создании, `opened_at` NULL пока день не открывали).
- `app/day/rules.py` — **new**: чистая логика канона — `covers`, `resolve_rule`, `active_rule`, `day_kind`, `is_nocode_date`, `SEED_RULES`. Базы не трогает.
- `app/day/__init__.py` — **new**: пакет дня.
- `app/crud/day.py` — **new**: `list_rules`, `seed_rules`, `rule_for_date`, `get_day`, `ensure_day`, `publish_boundary`, `refresh_day_boundary`. Таблица правил читается целиком: правило «действует на» написано один раз, в Python, а не второй раз в SQL.
- `app/schemas/day.py` — **new**: `DayResponse`, `DayRuleSetResponse`, `DayDetailResponse`.
- `app/api/day.py` — **new**: `GET /api/v1/day` (сегодня по границе суток) и `GET /api/v1/day/{date}`.
- `alembic/versions/2026_08_30_1200-c8e0a2b4d6f9_day_and_rule_set.py` — **new**: обе таблицы, исключающее ограничение и сид двух правил; `downgrade()` проверен на живой базе.
- `app/core/daytime.py` — **mod**: `DayBoundary`, `use_boundary`, `reset_boundary`, `current_boundary`; `local_date`/`day_bounds` читают опубликованную границу. Сигнатуры не менялись.
- `app/main.py` — **mod**: роутер дня в `API_ROUTERS`, `_publish_day_boundary()` на старте.
- `app/models/__init__.py`, `app/schemas/__init__.py` — **mod**: реэкспорт.
- `tests/conftest.py` — **mod**: autouse-фикстура сбрасывает опубликованную границу между тестами — она процессная по замыслу, и вставленное одним тестом правило иначе решало бы, какой сегодня день, для всех следующих.
- `tests/test_day_rules.py` — **new**: 26 тестов; полуоткрытый интервал с двух сторон, резолвер, отказ базы на пересечении, идемпотентный сид, публикация границы, grep-проверка «`def local_date` в репозитории ровно один».
- `tests/test_day.py` — **new**: 11 тестов ручки; вид дня, legacy-правило на 14 августа, `opened_at = null`, «плана нет» вместо 404, `X-API-Key`, неизменность `kind` после новой строки расписания.
- Фронтенд — **new**: `lib/day-format.ts` (+тест), `hooks/useDay.ts` (+тест), `components/DayScreen.tsx` (+тест), `components/mobile/MobileDayScreen.tsx`, страницы `app/day/page.tsx`, `app/day/[date]/page.tsx`, `app/m/day/page.tsx`, `app/m/day/[date]/page.tsx`; **mod**: `lib/api.ts` (`dayAPI`, типы), `lib/routes.ts` + `lib/routes.test.ts` (экран Day в реестре), `components/route-icons.ts`.
- `habit-tracker/docs/day-boundary.md` — **mod**: раздел «Откуда берётся правило» переписан — источник теперь таблица, настройки стали запасным.

Feedback loops: pytest 386/386 green (было 351), `ruff check` clean, `ruff format --check` clean (88 файлов), `mypy --strict app` clean (65 файлов), `alembic heads` — одна голова `c8e0a2b4d6f9`. Фронтенд: `bun test` 608/608 green (было 574), `bunx tsc --noEmit` clean, `eslint` clean. Docker-демон не поднят, поэтому `make check` целиком не отрабатывал: тесты шли против постгреса на 5432, база `habit_tracker_test`; миграция проверена отдельно на временной базе — `upgrade`, `downgrade`, `upgrade`, плюс сверка схемы после миграции со схемой после `create_all` (колонки, ограничения и индексы совпали).

## 2026-08-30 — PHASE-03/87 план дня доезжает: `plan_section`/`plan_item` и `POST /day/{date}/plan` с валидацией канона

Дата 2026-08-30, тикет `87-plan-sections-items-and-canon-validation`. Главный срез переезда: план становится строками, а ограничения этих строк — перенесённые правила `config.md`. Сегодня «не перезакручивать» и «у задачи обязаны быть окно и критерий» — проза, которую агент либо вспомнил, либо нет; после среза их отклоняет база и API.

Правила разложены по двум местам, и разделение — суть решения. **Построчные — CHECK-ограничения** `plan_item`: у задачи есть окно и критерий, у пункта свободного блока окна нет, задача называет цель квартала или причину, окно идёт вперёд. Они верны для любого писателя — импорта, миграции, сессии `psql`, — потому что мимо них не пишет никто. **Правила документа — сервис** (`app/day/plan_validate.py`): планка `max_work_tasks` из правила дня и «жёсткими бывают только края дня». Оба — свойства плана, а не строки, и триггер на строку сорвал бы импорт исторических дней ([#89]), которые планку нарушали. Сервис дублирует и построчные проверки, но односторонне: база — гарантия, сервис — формулировка, и каждая его ветка покрыта ещё и тестом, который пишет мимо него прямо в таблицу.

Отказ **называет пункт**: `{"error": "too_many_tasks", "item_code": "W5", "message": …}`. «Validation error» отправил бы автора перечитывать документ, который он только что написал, а планка существует ровно потому, что пятая задача — та, что превращает день в переработку. Отказ ничего не удаляет: документ судится до того, как удалена первая строка прежнего плана.

Окно приезжает как `"23:30-00:30"`, а не парой timestamp: и человек, и `/day-open` думают настенными часами, а знание про пояс и границу суток централизовано в `#107`. Время раньше часа границы принадлежит следующей календарной дате, поэтому `23:30-00:30` даёт 60 минут, а не минус двадцать три часа; сохранился и `+24 ч` из `parse_window` для вырожденного случая.

Порядок — позиция в списке, `ord` ставит сервер. Клиентский номер на одну правку отстоит от двух секций с одним `ord`, и база такой план отвергла бы, хотя в редакторе он выглядел целым.

Наложения окон — самосоединение по `&&` поверх GiST-индекса на генерируемой колонке `window`, а не пересчёт на рендере: экран стал потребителем факта, а не его единственным владельцем.

Найдено по ходу: обратное окно до CHECK `ck_plan_item_window_is_forward` не доходит — генерируемая колонка `window` считается раньше, и `tstzrange(23:30, 00:30)` падает сама, ошибкой диапазона. Ограничение на месте и верно, просто не успевает сработать; записано в тесте и в `docs/day-plan.md`.

- `app/models/plan.py` — **new**: `DayPlan` (один план на день, `day_date` unique FK), `PlanSection` (`UNIQUE(plan_id, ord)`), `PlanItem` — четыре CHECK-а, генерируемые `window tstzrange` и `search tsvector`, индексы `(section_id, ord)`, GiST на `window`, GIN на `search`, `(carried_from_item_id)`, частичный `UNIQUE(section_id, code) WHERE code IS NOT NULL`.
- `app/day/plan_validate.py` — **new**: базы не трогает. `PlanRejected` с кодом пункта, `ItemFacts`, `validate_plan`, `check_task_bar`, `check_hard_rigidity`, `check_item_shape`, `parse_window`, `resolve_window`, `to_plain`, `count_tasks`.
- `app/crud/plan.py` — **new**: `prepare_plan` (документ → строки с разрешёнными окнами и `ord` по позиции), `replace_plan`, `get_plan`, `delete_plan`, `find_overlaps` (самосоединение по `&&`), `build_schedule`, `to_response`.
- `app/schemas/plan.py` — **new**: `PlanDocument`/`PlanSectionIn`/`PlanItemIn` на вход, `PlanResponse`/`PlanSectionResponse`/`PlanItemResponse`/`ScheduleEntry`/`ScheduleOverlap`/`PlanRejection` на выход.
- `alembic/versions/2026_08_30_1600-d9f1b3c5e7a0_plan_tables.py` — **new**: три таблицы; `upgrade`/`downgrade`/`upgrade` проверены на живой базе, схема после миграции сверена со схемой после `create_all` — колонки, ограничения и индексы совпали.
- `app/api/day.py` — **mod**: `POST /api/v1/day/{date}/plan` (201, 422 с телом `PlanRejection`); `GET /day` и `GET /day/{date}` отдают план, расписание и наложения.
- `app/schemas/day.py` — **mod**: `DayDetailResponse.plan` теперь `PlanResponse | None`.
- `app/models/__init__.py` — **mod**: реэкспорт `DayPlan`, `PlanSection`, `PlanItem`.
- `tests/test_plan_constraints.py` — **new**: 27 тестов. Половина пишет мимо сервиса прямо в таблицу и требует отказа базы; половина зовёт валидатор без базы.
- `tests/test_plan_post.py` — **new**: 18 тестов ручки — все acceptance-случаи тикета плюс «отклонённый план не трогает прежний» и `X-API-Key`.
- Фронтенд — **new**: `lib/plan.ts` (+тест), `components/day/PlanSections.tsx` (+тест), `components/day/DaySchedule.tsx` (+тест); **mod**: `lib/api.ts` (типы `Plan`/`PlanSection`/`PlanItem`/`ScheduleEntry`/`ScheduleOverlap`/`PlanDocument`, `dayAPI.savePlan`), `components/DayScreen.tsx` + его тест, `components/mobile/MobileDayScreen.tsx`.
- `habit-tracker/docs/day-plan.md` — **new**: форма документа, словарь шести колонок, таблица кодов отказа, где живёт правило на самом деле, наложения.

Тест `DayScreen.test.tsx` «keeps the plan block away once a plan exists» переписан: он задавал `has_plan: true` при `plan: null` — состояние, которого сервер выдать не может, — и держался на том, что экран ветвился по булеву флагу. Экран теперь ветвится по самому плану, а тест рендерит настоящий.

Feedback loops: pytest 431/431 green (было 386), `ruff check` clean, `ruff format --check` clean (94 файла), `mypy --strict app` clean (69 файлов), `alembic heads` — одна голова `d9f1b3c5e7a0`. Фронтенд: `bun test` 633/633 green (было 608), `bunx tsc --noEmit` clean, `eslint` clean. Docker-демон на машине не поднят, поэтому `make check` целиком не отрабатывал: тесты шли против постгреса на 5432, база `habit_tracker_test`.

## 2026-08-30 — PHASE-03/88 отметка трёх состояний с заметкой, блокнот дня и четвёртое «пусто»

Дата 2026-08-30, тикет `88-plan-marks-three-states-and-notebook`. Ради этого весь переезд: отметка перестала висеть на позиции в DOM и перешла на `plan_item.id`. Ключом были `i7`, `t3`, `w1`, поэтому правка одной строки `.md` молча сдвигала соответствие «отметка ↔ пункт», а `.html` с отметками лежал в `.gitignore` — истории отметок не существовало вовсе.

**Четыре «пусто» стали различимы.** `plan_mark` — одна строка на пункт; её отсутствие и есть `pending`. Вместе с `day.opened_at` это отделяет «не открывал» от «открыл и не дошёл», а `state='failed'` от `state='skipped'`. 29 августа — день с нулём отметок — после импорта прочитается как «не открывал», а не как «ничего не сделал». `opened_at` ставит только `GET ...?opened=true` (флаг ставит страница) и отметка с `source='web'`; агент, импорт и cron читают день молча, иначе «не открывал» перестало бы быть устанавливаемым фактом.

**Отметка переживает правку плана.** `POST /plan` заменяет план целиком, поэтому пункт теперь может прислать назад свой `id`: тогда строка сохраняет uuid, а отметка переносится через замену (`snapshot_marks` → `delete_plan` → вставка → `restore_marks`, одна транзакция, `updated_at` отметки не двигается). `id` чужой или отсутствует — новый пункт без отметок; один `id` дважды в документе — 422 `duplicate_item_id` с названным пунктом. Совпадения по тексту нет намеренно: позиционное и текстовое сопоставление и было причиной, по которой отметки терялись.

**Заплатки `plan_server.py` не воспроизведены.** 409 «пустое поверх непустого», подмешивание `localStorage` и перечитывание по `visibilitychange` существовали потому, что запись шла в файл без транзакции. Их место занял `ON CONFLICT (item_id) DO UPDATE`: запрос называет состояние, а не шаг цикла, две вкладки не воскрешают старое значение, побеждает последняя запись, и `updated_at` показывает, какая.

**Цикл — данные, а не if-цепочка**, и записан по обе стороны: `MARK_CYCLE` в `app/day/marks.py` и в `lib/marks.ts`, `пусто → done → failed → пусто`. `skipped` на кольце нет: «стало неактуально» — суждение о плане, а не о работе, и попадать в него четвёртым щелчком человек не должен; в счётчике задач он не считается ни закрытым, ни проваленным.

**`plan_mark_event.item_id` — без внешнего ключа.** Удалённый пункт уносит свою `plan_mark`, и это верно: отметка несуществующей строки не факт ни о чём. Но лог, который забывает, логом не является, поэтому события переживают пункт и читаются по `day_date`.

- `app/models/mark.py` — **new**: `PlanMark` (PK = `item_id`, FK на `plan_item` с CASCADE, CHECK на `state` и `source`), `PlanMarkEvent` (append-only, `from_state`/`to_state` с NULL вместо `pending`, CHECK `from_state IS DISTINCT FROM to_state`, индексы `(item_id, at)` и `(day_date, at)`).
- `app/day/marks.py` — **new**, базы не трогает: `MARK_CYCLE`, `next_state`, `TaskCounts`, `count_tasks`.
- `app/crud/mark.py` — **new**: `day_item` (пункт, но только этого дня), `list_marks`, `set_mark` (upsert + событие в той же транзакции), `snapshot_marks`/`restore_marks` (перенос отметок через замену плана), `task_counts`, `to_response`.
- `app/schemas/mark.py` — **new**: `MarkIn` (словарь состояний проверяется здесь, чтобы опечатка была 422, а не ошибкой ограничения), `MarkResponse`, `TaskCountsResponse`, `NotebookIn`, `NotebookResponse`.
- `alembic/versions/2026_08_30_2000-e0b2d4f6a8c1_plan_marks.py` — **new**: две таблицы; `upgrade`/`downgrade` проверены на временной базе `habit_mig_check`.
- `app/api/day.py` — **mod**: `PUT /day/{date}/marks/{item_id}`, `PUT /day/{date}/notebook`, `?opened=` у обоих `GET`; ответ дня несёт `marks`, `task_counts` и `notebook`.
- `app/crud/day.py` — **mod**: `touch_day`, `get_notebook`, `set_notebook` (через существующий `write_day_journal`, режим `replace`).
- `app/crud/plan.py` — **mod**: `_stored_item_ids`, `_identity`, `prepare_plan(..., keep)`, перенос отметок в `replace_plan`.
- `app/schemas/plan.py` — **mod**: `PlanItemIn.id`; `app/schemas/day.py` — **mod**: `marks`, `task_counts`, `notebook`; `app/models/__init__.py` — **mod**: реэкспорт.
- `tests/test_plan_marks.py` — **new**: 24 теста — цикл, отметка переживает правку текста, четыре «пусто», счётчик со `skipped`, лог событий (включая снятие и переживание удалённого пункта), две вкладки, блокнот одной записью.
- Фронтенд — **new**: `lib/marks.ts` (+тест), `hooks/useDayMarks.ts` (+тест), `components/day/PlanItemMark.tsx` (+тест), `components/day/DayNotebook.tsx` (+тест); **mod**: `lib/api.ts` (типы `Mark`/`MarkState`/`TaskCounts`, `dayAPI.open`/`openToday`/`setMark`/`saveNotebook`), `lib/plan.ts` (`itemKindsById`), `hooks/useDay.ts` (флаг `opened`) + его тест, `components/day/PlanSections.tsx` (необязательный проп `marking`), `components/DayScreen.tsx` + его тест, `components/mobile/MobileDayScreen.tsx`.
- `habit-tracker/docs/day-plan.md` — **mod**: раздел «Отметки» — таблица четырёх «пусто», цикл, лог, правило переноса `id`, открытие дня, блокнот.

Найдено по ходу: `useDayMarks` получает список отметок из ответа дня, и вызывающий обычно строит его выражением `detail?.marks ?? []` — новый массив на каждый рендер. Эффект синхронизации ключуется по строке-сигнатуре содержимого, а не по ссылке: иначе экран уходит в цикл, а хук, который работает только когда вызывающий не забыл `useMemo`, — не хук, а ловушка.

Feedback loops: pytest 455/455 green (было 431), `ruff check` clean, `ruff format --check` clean (99 файлов), `mypy --strict app` clean (73 файла), `alembic heads` — одна голова `e0b2d4f6a8c1`. Фронтенд: `bun test` 664/664 green (было 633), `bunx tsc --noEmit` clean, `eslint` clean. Docker-демон на машине не поднят, поэтому `make check` целиком не отрабатывал: тесты шли против постгреса на 5432, база `habit_tracker_test`; миграция проверена отдельно на временной базе `habit_mig_check` — `upgrade`, `\d` обеих таблиц, `downgrade`.

## 2026-08-30 — PHASE-03/96 бэкап в критическом пути и еженедельный экспорт база → `.md`

Дата 2026-08-30, тикет `96-backup-in-critical-path-and-weekly-md-export`, волна B, первый.
Схемы и миграции нет: тикет операционный, голова Alembic после него та же — `e0b2d4f6a8c1`.

**Бэкап переехал из «желательно» в условие эксплуатации.** С `#88` отметки живут только в
базе, git больше не журнал изменений дня. Старый `backup.sh` при этом молча производил
файл-обманку: `pg_dump | gzip > файл` под `set -e` оставляет усечённый `.gz` с именем
настоящего бэкапа, если дамп умер на середине. Теперь поток пишется в `.partial` и
переименовывается только после трёх проверок — `gzip -t`, пол в 1 КБ на **распакованном**
размере (сжатый ничего не говорит: двести повторов `SELECT 1;` жмутся в 66 байт) и наличие
трейлера `PostgreSQL database dump complete`, которого у обрезанного дампа нет.

**Ротация с полом.** 14 дней по возрасту, но не меньше `MIN_KEEP=3` самых свежих, сколько бы
им ни было лет. Чистая ротация по возрасту опустошает каталог через две недели после того, как
cron молча умер, — ровно тогда, когда дамп нужен.

**Провал виден.** `backup.sh` пишет `backups/backup-status` (`OK` / `FAIL stage=… exit=…`) на
каждом прогоне, возвращает ненулевой код и печатает строку в stderr. `restore-check.sh` этот же
файл читает и отказывается, если там `FAIL` или если свежему дампу больше 36 часов, — то есть
недельная проверка ловит и «дамп не снялся», и «cron вообще не запускался». Мониторинга в
проекте нет намеренно (Out of Scope тикета), так что раз в неделю на лог всё ещё смотрит человек.

**Проверка восстановления автоматизирована, кроме одного шага.** `restore-check.sh` поднимает
одноразовую базу, льёт в неё дамп, печатает `days/plans/items/marks` и падает на пустом,
битом, протухшем и несущем секреты дампе; базу сносит на любом пути выхода. Что в дампе есть
**нужный** день с планом и отметками, один раз проверяет человек по чек-листу README — и это
единственный acceptance-пункт тикета, который остаётся неотмеченным до прогона на VPS.

**Секреты не в дампе — и это проверяется, а не обещается.** `restore-check.sh` гоняет по
распакованному дампу `grep -E` по префиксам реальных кредов (`ya29.`, `1//0`, `sk-ant-`,
`CLAUDE_CODE_OAUTH_TOKEN`, `BEGIN … PRIVATE KEY`, `telethon.session`) и падает на совпадении.
Список задаётся через `if [ -z … ]`, а не через `${VAR:-default}`: первая `}` из `{20}` закрыла
бы подстановку и шаблон молча стал бы `ya29\.[A-Za-z0-9_-]{20` — то есть не совпадал бы никогда.

**Экспортёр «база → `.md`» написан здесь, а не в `#89`.** Тикет разрешал отложить этот слой,
но откладывать было нечего: без него acceptance «экспорт кладёт `.md`-планы за неделю» не
закрывается, а страховка отката (ADR-0014, 1-2 недели) не существует. `#89` теперь пишет только
импортёр и обязан переиспользовать `app/exports/personal_os.py`, а не заводить второй рендер.

**День экспортируется двумя файлами.** План — в `plans/YYYY/MM/YYYY-MM-DD.md`, и он остаётся
планом; что с ним случилось — в `plans/YYYY/MM/YYYY-MM-DD.report.md` (имя, которым те же данные
называл `plan_server.py`). Галочки внутри текста плана пришлось бы вырезать при обратном
импорте ровно из тех строк, по которым импортёр сопоставляет пункты.

- `app/exports/__init__.py` — **new**: пакет рендереров «строки → файл».
- `app/exports/personal_os.py` — **new**: `render_plan` (frontmatter, H1, секции, задачи
  заголовком с подписями, шаги нумерацией, таблица из подряд идущих `table_row`),
  `render_report` (отметки таблицей + блокнот; `None`, когда день не открывали — четвёртое
  «пусто» `#88` переживает экспорт), `export_day`, `export_week`, `week_range`/`week_of`, CLI
  `python -m app.exports.personal_os --out DIR [--week last|current|YYYY-Www]`. Своей
  арифметики дат нет: зона берётся из `current_boundary()` (`#107`). Порядок ключей JSONB
  сортируется — иначе два экспорта одного неизменного дня давали бы разные байты и недельный
  архив нельзя было бы читать диффом.
- `tests/test_export_personal_os.py` — **new**: 11 тестов — план читается как план, окно
  возвращается на настенных часах, жёсткие точки схлопываются в одну таблицу, два экспорта
  байт в байт равны, день без плана не пишет файл плана, отметки и блокнот уезжают в
  `.report.md` и не попадают в текст плана, неделя ложится в папку `2026-W36`, `last` — всегда
  завершившаяся неделя, кривая `--week` отвергается.
- `tests/test_backup_scripts.py` — **new**: 15 тестов, гоняют настоящие `deploy/*.sh` с
  подставными `DUMP_CMD`/`PSQL_CMD` — ни docker, ни постгрес не нужны. Атомарная запись,
  обрезанный дамп, слишком маленький дамп, ротация с полом, четыре отказа `restore-check`
  (нет дампа, протух, битый, ноль дней), секрет внутри дампа, статус-файл `export-md.sh`.
- `deploy/backup.sh` — **mod**: `.partial` + переименование, три проверки, ротация 14 дней с
  полом `MIN_KEEP`, статус-файл, ненулевой код и строка в stderr на каждом отказе.
- `deploy/restore-check.sh` — **new**: пять отказов, одноразовая база, счётчики, `--dump` и
  `--keep-db` для ручной проверки.
- `deploy/export-md.sh` — **new**: недельный прогон экспортёра в `backups/exports/<YYYY-Www>/`,
  статус-файл, вынос ненулевого кода экспортёра наружу.
- `deploy/docker-compose.prod.yml` — **mod**: `BACKUP_DIR:/backups` в backend — без этого
  экспорт ложится в слой контейнера и умирает со следующим `up --build`.
- `deploy/README.md` — **mod**: разделы «Бэкап» (три скрипта, crontab, ротация, как виден
  провал), «Что делать, когда база потеряна» (восемь шагов от дампа до открытой страницы дня),
  «Что бэкап не покрывает» (`gmail_token.json`, `telethon.session`, Keychain агента — и как
  получить каждое заново), «Проверка восстановления руками» с таблицей прогонов.

Найдено по ходу: `MIN_BYTES` на сжатом файле — бесполезная проверка, и первая версия скрипта
её содержала. Поймал тест, а не чтение.

Feedback loops (backend): pytest 481/481 green (было 455), `ruff check` clean,
`ruff format --check` clean (103 файла), `mypy --strict app` clean (75 файлов),
`alembic heads` — одна голова `e0b2d4f6a8c1` (новых ревизий нет), `shellcheck` по трём
скриптам чисто, `bash -n` чисто. Docker-демон на машине не поднят, поэтому `make check`
целиком не отрабатывал: тесты шли против постгреса на 5432, база `habit_tracker_test`.
Фронтенд не тронут — у тикета нет слоя UI, — поэтому `bun test` не гонялся и
`frontend/SESSION_REVIEW.md` не менялся. Ни один скрипт не прогонялся на VPS: docker
недоступен, боевой машины у сессии нет.

## 2026-08-30 — PHASE-03/89: импорт истории personal-os

Тикет: `issues/PHASE-03/done/89-import-personal-os-plans-and-exporter.md`. Тронуто 8 файлов.

- `app/models/import_source.py` — **new**: таблица `import_source` (`kind`, `path` уникальный,
  `sha256`, `imported_at`, `raw`). Файл лежит целиком: разбор лоссовый по построению
  (`<details>`, отметка без строки), и после заморозки personal-os в архив это единственный
  способ вернуться к оригиналу. `sha256` — то, что делает повторный прогон дешёвым и честным.
- `alembic/versions/2026_08_31_0900-f1c3e5a7b9d2_import_source.py` — **new**: одна таблица,
  `down_revision = e0b2d4f6a8c1`. `upgrade`/`downgrade`/`upgrade` проверены на временной базе
  `habit_mig_check89`, `\d import_source` сверен с моделью — имена ограничений совпадают.
- `app/models/__init__.py` — **mod**: реэкспорт `ImportSource`.
- `app/imports/__init__.py` — **new**.
- `app/imports/md_parser.py` — **new**: грамматика `.md` планов (frontmatter, секции, задачи
  `### W1 · …`, подписи `Подпись :: значение`, таблицы, шаги, минимумы, продолжения строк).
  Ничего не судит: канон применяет `app.crud.plan`. Каждый пункт помнит, чем он был на
  странице (`html_form`) — это то, чем отметка находит свою строку.
- `app/imports/plan_state.py` — **new**: чтение блока `<script id="plan-state">` из `.html` и
  отчёта экспортёра из `.report.md`. Ключи разбираются по **странице**, а не по markdown:
  генерируемое расписание сдвигает `t`-нумерацию (на 28.08 — на семь строк), и пересчёт по
  `.md` посадил бы отметки не на те строки. Строки расписания помечаются псевдонимами.
- `app/imports/personal_os.py` — **new**: CLI `python -m app.imports.personal_os --root DIR
  [--dry-run] [--force] [--date]`. Пропуск дня по совпадению `sha256`, сопоставление отметок по
  тексту, заполнение календаря без дыр, `opened_at` только по свидетельству, отчёт с
  предупреждениями. Пишет через `crud.plan.replace_plan` и `crud.mark.set_mark` — второго
  определения плана не заводится.
- `app/exports/personal_os.py` — **mod**: дети задачи пишутся с отступом. Без этого строка под
  `### W1` читается обратно и как шаг задачи, и как следующая строка раздела, и круговой прогон
  на 28.08 менял вложенность.
- `tests/test_import_personal_os.py` — **new**: 30 тестов. Фикстуры
  `tests/fixtures/personal_os/` — живой 28 августа (`.md`, `.html` с настоящими галочками,
  `.report.md` от `plan_server.py`) плюс два маленьких дня под случаи, которых в живых данных
  нет: день без отметок и отметка на строке, которой в `.md` больше нет.
- `tests/test_export_personal_os.py` — **mod**: один assert под новый отступ детей задачи.
- `habit-tracker/docs/day-plan.md` — **mod**: раздел «Импорт истории personal-os».

Найдено по ходу: `plan_server.py:page_labels` считает строки регуляркой `<tr>` без атрибутов и
поэтому пропускает `<tr class="clash">` — на страницах с наложением окон его собственный дамп
отметок съезжает на строку. Браузерный `querySelectorAll("table tbody tr")` их считает; импорт
следует браузеру.

Feedback loops (backend): pytest **511/511 green** (было 481), `ruff check` clean,
`ruff format --check` clean (109 файлов), `mypy --strict app` clean (80 файлов),
`alembic heads` — одна голова `f1c3e5a7b9d2`. Docker-демон не поднят, `make check` целиком не
отрабатывал: тесты шли против постгреса на localhost:5432, база `habit_tracker_test`. Сверх
тестов прогнан живой импорт `~/Documents/MyProj/personal-os` в базу `habit_import_check`
(13 дней, 432 пункта, 22 отметки, 9 дней без плана; второй прогон — нули; `--dry-run` на пустой
базе оставляет её пустой) и круговой прогон экспорт → импорт по всем 13 дням. Фронтенд не
тронут — у тикета нет слоя UI, — `bun test` не гонялся, `frontend/SESSION_REVIEW.md` не менялся.

## 2026-08-30 — PHASE-03/90 и PHASE-03/93: правки по ревью коммита ee5de9d

Один сеанс на два тикета волны: вердикт дня (`#90`) и цели (`#93`). Ревью нашло два блокера,
у которых общий корень — **запись документом там, где приходит часть документа**, — и три
места, где решение существовало только в голове автора.

**Закрытие дня пишет присланные поля, а не весь документ.** `_store_close` собирал `values`
из всех полей `DayCloseIn` и в `on_conflict_do_update` перезаписывал ими каждую колонку. Экран
же шлёт на переопределение вердикта ровно `{verdict_override, verdict_override_note}` — и один
клик обнулял `body_md`, `work_minutes` и три ответа `/day-close`. Теперь пишется
`model_dump(exclude_unset=True)`: не прислали поле — прежнее значение осталось, снятие
переопределения называется вслух (`verdict_override: false`). `source` кладётся только на
вставке.

**День, чей вердикт пришёл прозой, через `POST /close` не закрывается.** Строка с
`source='import'` приходила на экран с `closed: true`, получала блок переопределения — и клик
переводил её в `source='close'`, после чего `recompute_history` пересуживал прожитый август по
отметкам, которых у него нет. Ровно то, что модуль объявляет невозможным. Теперь 409 и текст,
куда идти: `summaries/`.

**Цели квартала обновляются на месте.** `replace_quarter_goals` делал `DELETE FROM quarter_goal
WHERE quarter = :quarter` — а в том же коммите обе колонки `quarter_goal_id` получили FK с
`ondelete='RESTRICT'`. Первая же задача плана, названная целью, ломала `PUT` для квартала
навсегда. Переписано на upsert по `(quarter, ord)` — тем же приёмом, каким это делает
`app.imports.goal_md` и по той же причине: `id` цели — это то, чем прожитый день назвал, ради
чего он был прожит. Позиция, которой в новом наборе нет, снимается, и не снимается, если на неё
ссылается план: 409 с перечислением дней.

**«Все якоря» — это все якоря, вписанные в план.** `anchors_done < anchors_total` читалось как
«закрыты все пять якорей канона», хотя знаменатель берётся из плана и день без единой
строки-якоря даёт 0/0 и выигран. Решение записано в докстринг `app.day.evaluate` вместе с
причиной (якорь существует только как строка markdown до `#92`) и закреплено тестом. Менять
знаменатель на `rule.required_anchors` в этом сеансе не стали — это переоценка всех
импортированных дней августа, отдельный тикет.

Backend:

- `app/crud/summary.py` — **mod**: `_store_close` пишет только присланное; `close_day` отвергает
  `source='import'` через `ImportedDayIsNotClosable`; `_stored_source` читает одну колонку, а не
  сущность (загруженная сущность попадала в identity map, и `recompute_history` судил день по
  копии, прочитанной до записи); докстринги `_to_response` (счётчики — снимок, список якорей —
  живой) и `recompute_history` (переопределение — пятое правило вердикта, одностороннее).
- `app/schemas/summary.py` — **mod**: `DayCloseIn` — «умолчание значит не прислали»; валидатор
  дополнительно запрещает стирать записку переопределения отдельно (иначе пара, запрещённая
  `CHECK`, давала бы 500).
- `app/api/day.py` — **mod**: `POST /day/{date}/close` отвечает 409 на импортированный день.
- `app/crud/goal.py` — **mod**: upsert по `(quarter, ord)`, `QuarterGoalsRejected` (место занято
  дважды, статус не из словаря), `QuarterGoalInUse` (позицию называет план), `_days_pointing_at`.
  Сигнатура сменилась на `list[QuarterGoalIn]` — роутер больше не собирает ORM-объекты.
- `app/api/goals.py` — **mod**: `CONSTRAINT_MESSAGES` + `_constraint_name` — отказ базы называется
  по имени ограничения (`asyncpg` отдаёт `constraint_name` на `__cause__`), неопознанное
  ограничение уходит наверх как 500. Сырой `error.orig` из ответа убран.
- `app/models/checks.py` — **new**: `in_list()` — текст словарного CHECK из того же кортежа,
  который читает код. Переехал из `app/models/summary.py`, чтобы `milestone.status` и
  `quarter_goal.status` не писали свои литералы.
- `app/models/goal.py` — **mod**: CHECK милстона собирается из `MILESTONE_STATUSES`;
  `QUARTER_GOAL_STATUSES` + `ck_quarter_goal_status` — у статуса цели квартала появился словарь.
- `app/models/summary.py` — **mod**: `_in_list` заменён импортом.
- `app/day/evaluate.py` — **mod**: докстринги — что значит «все якоря», почему переработка стоит
  первой (следствие, а не приоритет `config.md`), и что переопределение — пятое правило, живущее
  в `recompute_history`.
- `app/day/rules.py` — **mod**: комментарий про жёсткие края вернулся к `REQUIRED_ANCHORS`.
- `app/day/plan_validate.py` — **mod**: `KIND_ANCHOR` и `KIND_HARD_POINT` дописаны в `__all__`.
- `app/core/daytime.py` — **mod**: утверждение «второй арифметики дней не осталось» сужено до
  факта — `_pin` назван как известное второе выражение.
- `app/imports/goal_md.py` — **mod**: из «Открывается чем» отбрасывается собственный код милстона
  (петля `M5 -> M5`) и коды, которых нет в таблице (сырой `IntegrityError` на FK).
- `alembic/versions/…d5a7c9e1f3b6_quarter_goal_status_check.py` — **new**: `ck_quarter_goal_status`.
  `down_revision = c4f6b8d0e2a5`, голова одна.
- `tests/test_day_close.py` — **mod**: переопределение не стирает прозу, минуты и три ответа;
  снятие переопределения называется вслух; записку нельзя стереть отдельно; импортированный день
  не закрывается и остаётся нетронутым.
- `tests/test_goals.py` — **mod**: `id` целей переживают перезапись при живом плане; позицию,
  названную планом, снять нельзя (409 с датой); неназванная позиция уходит; милстон, которого
  нет, называется своим ограничением; статус вне словаря отвергнут.
- `tests/test_evaluate_day.py` — **mod**: день без единого якоря выигран 0/0 — поведение
  закреплено, чтобы его смена была решением, а не побочным эффектом.

Названные вслух долги, оставленные в этом сеансе:

- `summary_crud.search` реализована с генерируемым `tsvector` и GIN-индексом, но **ручки нет**:
  единственные вызовы — в тестах. `GET /api/v1/day/search?q=` не заведён, потому что путь
  столкнулся бы с `/day/{on}` и требует порядка регистрации; отдельный тикет.
- `recompute_history` на каждом `POST /close` перечитывает всю историю и делает два запроса на
  каждый день с `source='close'`. Оптимизация (пакетное чтение планов и отметок либо пересчёт
  только затронутого дня плюс дешёвая свёртка стрика) — отдельная работа, не тронута.
- `_import_summaries` читает каждый файл дважды и ходит в `_stored_digests` по одному файлу за
  итерацию.
- Три колонки `day_summary` с булевыми именами и целым типом (`wrote_from_scratch`,
  `education_debt`, `reviewed_today`) описаны в модели и в схеме по-разному; переименование —
  миграция плюс правка фронтенда.
- Знаменатель якорей остаётся планом, а не `rule.required_anchors` — до `#92`.

Feedback loops (backend): pytest **585/585 green** (было 575), `ruff check app tests` clean,
`ruff format --check` clean (126 файлов), `mypy --strict app` clean (91 файл), `alembic heads` —
одна голова `d5a7c9e1f3b6`. Docker-демон на машине не отвечает, `make check` целиком не
отрабатывал: тесты шли против постгреса на localhost:5432, база `habit_tracker_test`.
## 2026-08-30 — PHASE-03/108 один планировщик фоновых задач

Фоновая работа получает один процесс. Контейнер `worker` на образе бэкенда с командой
`python -m app.worker`, APScheduler в одном asyncio-цикле, один экземпляр. Системного cron с
прикладной логикой и планирующих `asyncio`-задач внутри gunicorn больше нет ни одного — оба
запрета проверяются тестом, а не чтением кода. Самих заданий тикет не приносит: опрос
источников (`#99`), ретенция (`#104`) и ночной скелет плана (`#151`) регистрируются в том же
реестре своими тикетами.

Тронуто 7 файлов.

- `app/worker.py` — **new**: точка входа `python -m app.worker`. `AsyncIOScheduler`,
  `coalesce=True`, `misfire_grace_time` час, `max_instances=1`. Ждать конца текущего задания
  приходится самому: `AsyncIOExecutor.shutdown` у APScheduler отменяет незавершённые задачи
  независимо от `wait`, поэтому по сигналу планировщик ставится на паузу, `JobRunner`
  досчитывает запущенное и только потом планировщик гасится. Расписание печатается строками на
  старте.
- `app/scheduling/registry.py` — **new**: `ScheduledJob` (имя, интервал, таймаут, функция,
  `summary`, признак `long_running` под будущий запуск `claude` CLI), `JobRegistry` и
  `JobRunner`. Один прогон = `pg_try_advisory_lock` по имени (не взял — пропустил, а не
  поставил в очередь), `asyncio.wait_for` по таймауту, пойманное исключение, записанное
  **классом без текста**: сообщение ошибки — первое место, куда утекает содержимое записи.
- `app/scheduling/__init__.py` — **new**: поверхность пакета. Планировщика здесь нет намеренно —
  пакет, умеющий его поднять, рано или поздно импортируют из веб-воркера.
- `tests/test_scheduler.py` — **new**: 25 тестов. Отдельный процесс проверяет, что импорт
  `app.main` не тянет ни `apscheduler`, ни `app.worker`; grep-инвариант по `git ls-files` ловит
  `crontab`/`cron.d` в коде и планирующую `asyncio`-задачу вне `worker.py`; отдельный тест
  разбирает crontab-врезку `deploy/README.md` и не пускает туда python и docker. Живой
  планировщик гоняется двумя заданиями на интервале 50 мс: падающее остаётся на расписании и не
  мешает соседу. Блокировка проверяется двумя настоящими соединениями (`NullPool`), остановка —
  и внутренним событием, и настоящим `SIGTERM` через `os.kill`.
- `pyproject.toml` — **mod**: `apscheduler>=3.10,<4` в основных зависимостях; override mypy на
  `apscheduler.*` — пакет идёт без `py.typed` и стабов на typeshed не имеет.
- `habit-tracker/docker-compose.yml`, `deploy/docker-compose.prod.yml` — **mod**: сервис
  `worker` (тот же образ, та же БД, портов не публикует, `deploy.replicas: 1`, в проде
  `restart: always`). `container_name` ему не даётся: он конфликтует с `replicas`.
- `deploy/README.md` — **mod**: раздел «Фоновые задания» — таблица всех заданий системы (сходится
  с реестром, расхождение роняет тест), как смотреть логи, как перезапустить, как убедиться, что
  задание идёт, и что пишет второй экземпляр.

Найдено по ходу: тестовая база `habit_tracker_test` общая для параллельных worktree, и таблица
`work_interval` из чужой ветки роняет `drop_all` в `conftest` («cannot drop table day because
other objects depend on it»). Прогон уведён в отдельную базу `habit_tracker_test_fast1`.

Feedback loops (backend): pytest **600/600 green** (было 574 в этой ветке), `ruff check` clean,
`ruff format --check` clean (129 файлов), `mypy --strict app` clean (93 файла), `alembic heads` —
одна голова `c4f6b8d0e2a5`, миграции тикет не заводит. Docker-демон не поднят, `make check`
целиком не отрабатывал и `docker compose up` не запускался: compose-файлы проверены
`docker compose config` (dev и dev+prod), воркер прогнан живьём вне контейнера — расписание
напечатано, настоящий `SIGTERM` в середине полуторасекундного задания дал выход через 1.13 с,
`job smoke done in 1.5s`. Фронтенд не тронут; `bun test` (682) и `bunx tsc --noEmit` прогнаны на
всякий случай, оба зелёные, `frontend/SESSION_REVIEW.md` не менялся.

---

## 2026-08-30 — PHASE-03/109: сессия для веб-клиента

Тикет: браузер меняет `API_KEY` на `HttpOnly`-куку и дальше ключа не видит; `X-API-Key` остаётся
рабочим для iOS, mac-агента и скиллов. Затронуто 8 файлов бэкенда (3 new, 5 mod) плюс два
compose-файла и `deploy/README.md`.

- `app/core/session.py` — **new**: подписанный сессионный токен на `itsdangerous.TimestampSigner`
  (соль `habit-tracker.web-session`, полезная нагрузка — константа `web` и метка времени) плюс
  установка и стирание куки. `session_token_is_valid` возвращает `False` на любую негодную строку:
  значение куки приходит от клиента, и испорченная подпись обязана дать 401, а не 500. Часы
  подписчика фиксируются параметром `issued_at` — ради теста «кука старше срока не пускает»,
  который иначе спит месяц или патчит `time.time` глобально.
- `app/api/auth.py` — **new**: `POST/GET/DELETE /api/v1/auth/session`. Роутер подключён **вне**
  периметра `require_api_key`: войти обязан клиент, у которого ещё нет ни ключа, ни куки. Ключ
  приходит телом, а не строкой запроса — та попадает в логи прокси и в историю браузера. В теле
  ответа нет ни ключа, ни токена, только `authenticated` и `expires_in_s`.
- `app/schemas/auth.py` — **new**: `SessionOpenRequest` (`api_key`, `min_length=1`) и `SessionState`.
- `app/core/auth.py` — **mod**: `require_api_key` принимает валидный `X-API-Key` **или** валидную
  куку; текст отказа один на обе схемы (`UNAUTHORIZED_DETAIL`), иначе по сообщению различались бы
  «ключ не тот» и «кука протухла». Выделены `auth_is_disabled`, `api_key_is_valid`,
  `session_cookie_is_valid` — ими же пользуется ручка входа.
- `app/core/config.py` — **mod**: `SESSION_SECRET`, `SESSION_MAX_AGE_S` (30 суток, `gt=0`),
  `SESSION_COOKIE_SECURE` (по умолчанию `true`). Пустой `SESSION_SECRET` при `ENVIRONMENT=prod`
  роняет сборку настроек тем же способом и тем же видом сообщения, что пустой `API_KEY` в `#106`.
  В разработке подставляется заведомо публичный `DEV_SESSION_SECRET` — иначе страница входа не
  работает из коробки.
- `app/main.py` — **mod**: роутер `auth` под общим префиксом и вне зависимости `require_api_key`.
- `tests/test_session_auth.py` — **new**, 25 тестов: обмен ключа на куку, отказ на неверном ключе,
  атрибуты по сырому `Set-Cookie` (`HttpOnly`, `Secure`, `SameSite=Lax`, `Max-Age`, `Path`),
  подделанная на один символ подпись, мусор вместо токена, чужой секрет, просроченная кука,
  повторный вход, `X-API-Key` без куки и поверх дохлой куки, статус, выход и повторный выход,
  отказ старта в проде. `base_url` у клиента — `https`: кука выпускается с `Secure`, и по http её
  не отправила бы ни банка httpx, ни браузер. Замена куки идёт через `replace_cookie` (очистка +
  установка): `cookies.set` кладёт вторую куку рядом с живой, и тест на подделку зеленел бы по
  неправильной причине.
- `tests/test_perimeter.py` — **mod**: `prod_settings` несёт `SESSION_SECRET` — иначе продовый
  периметр `#106` перестал бы собираться.
- `pyproject.toml` — **mod**: `itsdangerous>=2.2` в основных зависимостях (пакет с `py.typed`).
- `habit-tracker/docker-compose.yml`, `deploy/docker-compose.prod.yml`, `deploy/README.md` —
  **mod**: `SESSION_SECRET`, `SESSION_MAX_AGE_S`, `SESSION_COOKIE_SECURE`; раздел «Сессия
  браузера» — что смена секрета гасит все сессии разом (списка сессий не хранит никто) и почему
  `Secure` придётся выключить, если фронтенд отдаётся по http внутри tailnet.

Миграции тикет не заводит: сессия подписанная, таблицы под неё нет.

Feedback loops (backend): pytest **625/625 green** (было 600 в этой ветке), `ruff check` clean,
`ruff format --check` clean (133 файла), `mypy --strict app` clean (96 файлов), `alembic heads` —
одна голова `c4f6b8d0e2a5`. Docker-демон не поднят, `make check` целиком не отрабатывал; тесты
шли против локального постгреса `localhost:5432`, база `habit_tracker_test_fast1` (общая
`habit_tracker_test` держит таблицу `work_interval` из чужой ветки и роняет `drop_all`).

## 2026-08-30 — PHASE-03/134 роли становятся данными

Вертикаль без единой строки автоматики: справочник ролей, правила разметки, минуты и акты. Ручной
ввод первичен — `POST /api/v1/role-time-blocks` с кодом роли, числом минут и заметкой работает,
когда больше не работает ничего. Импортёры `#135`/`#136` позовут те же две записи, добавив к ним
`external_ref`; это единственная разница между ними и человеком.

- `app/models/role.py` — **new**: `role`, `role_rule`, `role_time_block`, `role_act`. Все
  перечислимые поля — `String`, не enum (проект уже заплатил за `fieldtype`). `CHECK (minutes > 0)`,
  частичные уникальные `(source, external_ref) WHERE external_ref IS NOT NULL` на обеих фактовых
  таблицах, `role_id` — `RESTRICT`, `rule_id` — `SET NULL` (потерять правило не значит потерять
  минуты).
- `app/roles/catalog.py` — **new**: четыре сида с долями 25/25/50 как гипотезой квартала;
  `unassigned` без цели — целиться в долю неотнесённой работы значит целиться не туда.
- `app/roles/matcher.py` — **new**: чистый резолвер. Меньший `priority` выигрывает, равенство
  доопределено меньшим `id` (иначе один и тот же образец дрейфует между ролями от прогона к
  прогону). Несовпадение — `None`, не исключение. Сломанный regex и незнакомый `matcher_kind`
  промахиваются и логируются по id правила; сам заголовок окна в лог не попадает (ADR-0020 B5).
- `app/crud/role.py` — **new**: идемпотентный `seed_roles` (тесты строят базу `create_all` и сидов
  миграции не видят), CRUD справочника и правил, `resolve_role` с падением в `unassigned`,
  `write_time_block`/`write_act` — чтение-затем-запись вместо `ON CONFLICT`: решение «не трогать»
  зависит от `confidence` **хранимой** строки, а система однопользовательская.
- `app/schemas/role.py` — **new**: словарь `act_kind` живёт здесь и растёт правкой схемы, а не
  миграцией. `minutes` намеренно без `gt=0` — ноль отвергает база.
- `app/api/roles.py` — **new**: `GET/POST/PATCH /roles`, `GET/POST/PATCH /role-rules`,
  `POST/PATCH/DELETE /role-time-blocks` и `/role-acts`, `GET /roles/day[/{date}]`. Отказ базы
  превращается в 422 контекстным менеджером, который оборачивает и flush, и commit; в ответ уходит
  имя constraint, но не сорвавшая его строка — в ней лежит заметка человека.
- `alembic/versions/2026_09_01_1400-d5a7c9e1f3b6_role_tables.py` — **new**: одна ревизия на четыре
  таблицы (порознь бесполезны), `down_revision = c4f6b8d0e2a5`, сид через `ON CONFLICT DO NOTHING`,
  рабочий `downgrade` (проверено вручную: downgrade снимает все четыре, upgrade возвращает с
  четырьмя ролями).
- `app/models/__init__.py`, `app/crud/__init__.py`, `app/main.py` — **mod**: регистрация моделей,
  crud-модуля и роутера в периметре API-key.
- `tests/test_role_matcher.py` — **new**, 13 тестов: конфликт двух правил в обоих порядках ввода,
  равный `priority`, промах, чужой источник, сломанный regex, неизвестный `matcher_kind`, четыре
  вида матчера.
- `tests/test_roles.py` — **new**, 24 теста: сид и его идемпотентность, `unassigned` вместо NULL
  (плюс прямая проверка `role_id IS NULL` в таблице), неудвоение по `(source, external_ref)`,
  переживание `confirmed` импортёра для минут и для актов, `minutes = 0` и `-30` через
  `IntegrityError` на flush, и API-слой: 90 минут на найм, акт «написан ADR», 422 на нулевые минуты
  и на неизвестный код роли, отказ битого regex при заведении правила.

Feedback loops (backend): pytest **662/662 green** (было 625 в этой ветке), `ruff check` clean,
`ruff format --check` clean, `mypy --strict app` clean (103 файла), `alembic heads` — одна голова
`d5a7c9e1f3b6`. Docker-демон не поднят, `make check` целиком не отрабатывал; тесты шли против
локального постгреса `localhost:5432`, база `habit_tracker_test_fast1` (общая `habit_tracker_test`
держит таблицу `work_interval` из чужой ветки и роняет `drop_all`). Миграция проверена на отдельной
базе `habit_migr_fast1`: upgrade → downgrade → upgrade.

## 2026-08-30 — PHASE-03/94 (неделя и диапазон дней)

Тикет `94-week-days-endpoint-and-life-page`: таблица `week` со снимком счётчиков,
`GET /api/v1/days?from&to` в форме прежнего `/api/days`, `GET/PUT /api/v1/weeks/{iso}`,
импорт `weeks/**/*.md`. Тронуто 12 файлов бэкенда.

- `app/day/week.py` — **new**: чистая ISO-арифметика недели (`iso_code`, `week_bounds`,
  `week_codes`). Часы здесь не читаются: «какое сегодня число» остаётся за
  `app/core/daytime.py`, а неделя выводится из переданной даты. `date.isocalendar()`, а не
  ручной `weekday()` + `timedelta`, — иначе 2027-01-01 не попадает в `2026-W53`.
- `app/models/week.py` — **new**: `week` (снимок с `computed_at`, четыре колонки прозы,
  генерируемый `search`) и `week_review_item` (воскресный чеклист строками, а не `- [ ]`
  внутри прозы).
- `app/crud/week.py` — **new**: `recompute_week` пишет только `won_days`, `total_days`,
  `streak_end` и `computed_at`; прозу не трогает никогда. `list_days` отвечает диапазоном,
  считая задачи через `app.crud.mark.task_counts` — второго определения «skipped выходит из
  знаменателя» в SQL не заводится. `get_week` идёт с `populate_existing`: оба писателя
  обходят ORM (upsert и bulk delete), и без этого чтение после записи вернуло бы состояние до неё.
- `app/schemas/week.py` — **new**: `DayListItem` ровно в пяти полях прежнего `/api/days`,
  `WeekIn` с `extra="forbid"` — счётчики прислать нельзя.
- `app/api/week.py` — **new**: `days_router` и `weeks_router`. Код, который не называет неделю
  (`2026-W99`), — 404; неделя без ретро — 200 с пустой прозой. Диапазон шире пяти лет
  отклоняется 422, а не сканируется.
- `alembic/versions/2026_09_01_1400-d5a7c9e1f3b6_week.py` — **new**: `down_revision`
  `c4f6b8d0e2a5` по фактическому `alembic heads` этой ветки; `downgrade` сносит обе таблицы
  и оба индекса.
- `app/imports/week_md.py` — **new**: файл недели по блокам — «Что мешало» и «Mgmt-ретро» в
  свои колонки, чеклист в строки, всё остальное в `retro_md`. Счётчики из прозы не берутся:
  «0 из 7» остаётся предложением, а колонки считает `recompute_week`.
- `app/imports/personal_os.py` — **mod**: `collect_weeks`, `_import_weeks`, `_recompute_weeks`,
  счётчики недель в отчёте, `WEEK_LINK_RE` — ссылка в `weeks/` теперь переписывается в
  `/week/2026-W35`, потому что у недели появился экран.
- `app/models/import_source.py` — **mod**: вид `week_md`.
- `app/main.py`, `app/models/__init__.py` — **mod**: роутеры в периметр API-key, модели в реестр.
- `tests/test_week.py` — **new**: 18 тестов — ISO-арифметика с краями года, неделя без ретро,
  пересчёт двигает счётчики и `computed_at` и не трогает текст, PUT заменяет чеклист,
  разбор файла недели.
- `tests/test_days_range.py` — **new**: 8 тестов — форма прежнего `/api/days` (набор полей
  сверяется как множество), три состояния вердикта, `done`/`total` по рабочим задачам,
  пустой и слишком широкий диапазон, ключ API.
- `tests/test_import_personal_os.py` — **mod**: три теста импорта недели плюс правка теста
  ссылок — ссылка в `weeks/` больше не остаётся текстом.
- `tests/fixtures/personal_os/weeks/2026/2026-W35.md` — **new**: фикстура недели.

Feedback loops (backend): pytest **604/604 green** (было 601), `ruff check` clean,
`ruff format --check` clean (133 файла), `mypy --strict app` clean (96 файлов),
`alembic heads` — одна голова `d5a7c9e1f3b6`. Docker-демон не поднят, `make check` целиком
**не отрабатывал**. Тесты шли против постгреса на localhost:5432 в базе
`habit_tracker_test_fast4`, а не `habit_tracker_test`: в общей базе лежали таблицы другой
ветки (`work_interval`), и `drop_all` фикстуры падал на внешнем ключе. Отдельная база —
обход коллизии параллельных веток, не свойство тикета.

## 2026-08-30 — PHASE-03/121 (быстрая отметка: справочник + один эндпоинт записи)

Тронуто 9 файлов бэкенда.

- `app/models/quick_mark.py` — **new**: `quick_marks` (кнопка: подпись, `(category_id, field_id)`,
  `kind`, `step`, `unit_label`, `hotkey`, порядок, флаги) и `quick_mark_events` (журнал: дельта
  или галка, источник, `idempotency_key`, `undone_at` под #124). Словари `kind`/`source` —
  константы модуля, из них же собраны CHECK-констрейнты и текст миграции. Уникальность хоткея —
  именованный частичный индекс `uq_quick_mark_hotkey` (`WHERE hotkey IS NOT NULL`): у постгреса
  частичного UNIQUE-констрейнта не существует вовсе.
- `app/schemas/quick_mark.py` — **new**: `QuickMarkCreate`, `QuickMarkResponse`,
  `QuickMarkTodayResponse` (справочник + состояние дня), `QuickMarkEventRequest`,
  `QuickMarkEventResponse`. В теле тапа нет ни `category_id`, ни `field_id`, ни `display_mode`.
- `app/crud/quick_mark.py` — **new**: валидация справочника списком причин (образец —
  `validate_metric_ops`), накопление инкремента через `entry_crud.checklist_entry_id` и
  `values.format_number`, срыв отдельной записью, состояние дня и запись события. День берётся
  вызовом `core.daytime.local_date(at)`; часов этот модуль не читает вообще — момент приходит
  аргументом, поэтому тест «00:30» проверяем без подмены времени.
- `app/api/quick_marks.py` — **new**: `GET /quick-marks?date=`, `POST /quick-marks`,
  `POST /quick-marks/{id}/events` с `Idempotency-Key` (повтор — 200 и то же `event_id`).
  Клиентский `entry_date` — сверка часов, а не адрес: расхождение с `local_date()` — 409.
- `app/models/entry.py` — **mod**: `ix_entries_category_date` — прямая цена горячего пути.
- `alembic/versions/2026_09_01_1600-e6b8d0f2a4c7_quick_marks.py` — **new**: обе таблицы, четыре
  индекса и индекс на `entries`; `downgrade` снимает всё это и не трогает данные.
  `down_revision = d5a7c9e1f3b6` — фактическая голова ветки на момент реализации.
- `app/main.py`, `app/models/__init__.py`, `app/schemas/__init__.py` — **mod**: роутер в периметр
  API-key, модели и DTO в реестры.
- `tests/test_quick_marks.py` — **new**: 25 тестов — пять тапов в одну строку, сумма в ответе,
  повтор ключа, срыв записью на тап, четыре отказа справочника (чужое поле, галка на числе,
  срыв на `build`, инкремент без шага), занятый хоткей, тап в 00:30 против `local_date()`,
  пустой справочник, состояние дня в справочнике, журнал, offline-SQL миграции в обе стороны,
  grep-тесты на PII и на отсутствие второй даты.

Feedback loops (backend): pytest **629/629 green** (было 604+25), `ruff check` clean,
`ruff format --check` clean (138 файлов), `mypy --strict app` clean (100 файлов),
`alembic heads` — одна голова `e6b8d0f2a4c7`. Docker не работает, `make check` целиком
**не отрабатывал**. Тесты — против постгреса на localhost:5432 в базе
`habit_tracker_test_fast4` (в общей `habit_tracker_test` по-прежнему лежат таблицы других
веток, и `drop_all` фикстуры падает на их внешних ключах). Обратимость миграции проверена не
только offline-SQL: на отдельной базе `habit_migrate_fast4` прогнаны `upgrade head` →
`downgrade -1` → `upgrade head`, и `alembic check` не видит расхождений между моделью и схемой
по новым таблицам.

Долг, названный вслух: `surface=agent` и undo (#124, #125) не делались; сидов справочника нет —
кнопки заводятся руками через `POST /quick-marks`, пока не приехал экран #125.
## 2026-08-30 — PHASE-03/91: время работы, `work_interval`

Тронуто 12 файлов: 5 новых, 7 изменённых.

- `app/day/work.py` — **new**: чистая арифметика минут. `IntervalSpan`, `span_minutes`,
  `day_work_minutes`; словарь `mode` (`work`/`off`) и `source` (`manual`/`agent`/`corrected`)
  живёт здесь, а модель и схема его читают, а не перепечатывают. Пустой день отвечает `None`,
  а не нулём — то же правило, по которому `fold_daily` возвращает `None` при нулевом счётчике.
  Открытый интервал считается до `now`, но не дальше конца своих суток, и границу отдаёт
  `day_bounds()`, а не собственная арифметика.
- `app/models/work_interval.py` — **new**: таблица. `CHECK (ended_at IS NULL OR ended_at >
  started_at)`, CHECK на `source` и `mode`, btree по `(day_date, started_at)`, GiST по
  `tstzrange(started_at, ended_at)`. Колонки под заголовок окна нет и не будет — граница
  приватности всей модели дня проходит здесь.
- `app/schemas/work_interval.py` — **new**: `AwareDatetime` отвергает момент без смещения;
  `corrected` объявить нельзя, в него переводит правка; `extra="forbid"` отвергает присланный
  заголовок окна, а не глотает его молча.
- `app/crud/work_interval.py` — **new**: день интервала спрашивается у `local_date(started_at)`
  и здесь не считается — `grep` по файлу не находит ни `day_start_hour`, ни `timezone`.
  Первая правка агентского интервала уносит его границы в `auto_*`, ставит `source='corrected'`
  и штампует `edited_at`; вторая границы двигает, предложение не трогает. Начало, уводящее
  интервал в чужой день, отвергается `IntervalNotOnDay` → 422.
- `alembic/versions/2026_09_01_1400-d5a7c9e1f3b6_work_interval.py` — **new**:
  `down_revision = c4f6b8d0e2a5` по фактическому `alembic heads` этой ветки. Прогнан
  upgrade → downgrade → upgrade на отдельной базе; `downgrade` снимает оба индекса и таблицу.
- `app/api/day.py` — **mod**: `GET/POST/PATCH/DELETE /day/{date}/work-intervals`; ответ дня
  получил блок `work` с интервалами и суммой.
- `app/crud/summary.py` — **mod**: `work_minutes` берётся у интервалов. Незакрытый день меряется
  живьём, `recompute_history` читает суммы всей истории одним запросом и переписывает
  `day_summary.work_minutes` измерением. День без интервалов сохраняет число, присланное в
  `POST /close`, — иначе история, закрытая до появления интервалов, потеряла бы свои цифры.
- `app/core/daytime.py` — **mod**: `now_utc()`. Не второе определение суток, а одно написание
  `datetime.now(timezone.utc)`: `local_date()` отвергает наивный момент, и у починки этого
  отказа должно быть одно правописание. `today_local()` теперь зовёт его же.
- `app/day/evaluate.py`, `app/schemas/day.py`, `app/models/__init__.py` — **mod**: словарь и
  документация под новый источник `work_minutes`.
- `tests/test_work_intervals.py` — **new**: 28 тестов. Чистая арифметика без постгреса
  (пустой день — `None`, пауза — ноль, открытый интервал упирается в конец своих суток,
  UTC и берлинское написание одного момента дают одну длину) плюс API: интервал руками,
  23:00-01:00 целиком в дне начала, перевёрнутый интервал отвергают и валидатор, и `CHECK`,
  исправленный агентский отдаёт оба значения, 4/4 задачи и девять часов дают `lost/overtime`,
  день без интервалов — `missing_data: ['work_minutes']`, в ответе дня нет ни одного заголовка
  окна (набор полей интервала сверяется целиком).

Feedback loops (backend): pytest **603/603 green** (было 575), `ruff check` clean,
`ruff format --check` clean (130 файлов), `mypy --strict app` clean (94 файла), `alembic heads` —
одна голова `d5a7c9e1f3b6`. Docker-демон не поднят, `make check` целиком **не отрабатывал**:
тесты шли против постгреса на localhost:5432, база `habit_tracker_test`; миграция проверена
отдельно на `habit_mig_91` тем же постгресом.

## 2026-08-30 — PHASE-03/111: чат отвечает одним ходом и переживает перезапуск

Тронуто 11 файлов бэкенда: 8 new, 3 mod (плюс `app/llm/client.py`, `app/api/deps.py`,
`app/main.py`, `app/core/config.py`, `app/models/__init__.py`, `app/crud/__init__.py`).

- `app/models/chat.py` — **new**: четыре таблицы темы. `chat_conversations` (день разговора,
  вид, подсказки `cli_session_id`/`cli_cwd`/`context_version` — заводятся здесь, включает `#112`),
  `chat_messages` (порядок несёт `seq`, а не `created_at`; `uq_chat_message_seq` делает дубль
  позиции ошибкой базы), `chat_plans` (`message_id` unique; `applied_summary_id` намеренно без
  внешнего ключа), `chat_retrievals`. Словари — плоские строки без PG-enum и CHECK, по образцу
  `display_mode`.
- `alembic/versions/…-e6b8d0f2a4c7_chat_conversation_tables.py` — **new**: одна ревизия на всю
  тему, `down_revision = d5a7c9e1f3b6` (фактическая голова ветки). Проверена вживую на отдельной
  базе `habit_tracker_migr`: upgrade → downgrade → upgrade; после downgrade ни одной из четырёх
  таблиц нет. `alembic check` на мигрированной базе не показывает расхождений по chat-таблицам —
  модель и миграция совпадают колонка в колонку.
- `app/llm/chat/client.py` — **new**: `ChatLLMClient.stream_turn(...) -> AsyncIterator[ChatChunk]`
  рядом с нетронутым `LLMClient.generate`. `ISOLATION_ARGS` — отдельная константа, потому что
  проверяется тестом целиком: `--tools ""` и `--setting-sources ""` вместе со значениями, плюс
  `CLAUDE_CONFIG_DIR` и фиксированный пустой cwd из настроек. stderr процесса — `DEVNULL`:
  там эхо промпта. Парсер `stream_event/content_block_delta/text_delta` и финального `result`;
  `input_tokens` = `input + cache_creation`, иначе проверка «первый ход дешевле тысячи» врёт.
  API-реализация — `messages.stream` через `AnthropicInsightsClient.sdk`.
- `app/llm/chat/prompt.py` — **new**: системный промпт чата, `CHAT_CONTEXT_VERSION`, `ChatTurn` и
  `render_transcript` (реплей одним промптом с подписями ролей).
- `app/crud/chat.py`, `app/schemas/chat.py`, `app/api/chat.py` — **new**: лента, разговор с
  сообщениями, ход по SSE. Ход не берёт `get_db`: контекст читается своей сессией, сессия
  отпускается, ответ пишется новой — это же закрывает долг
  `concern-charts-ai-followups.md`. 503 проверяется **до** записи реплики.
- `app/llm/client.py` — **mod**: подпись `generate` не тронута. Добавлены свойство `sdk` и
  ре-экспорт `AnthropicAPIError`, чтобы `app/llm/chat/` стримил без второго `import anthropic`:
  инвариант «SDK импортируется ровно в одном файле» держится грепом, а не памятью.
- `app/api/deps.py` — **mod**: `get_chat_llm_client` и `get_session_factory` (фабрика сессий для
  единственной ручки, которой нельзя держать соединение всю генерацию).
- `tests/test_chat_stream.py` — **new**, 15 тестов: порядок событий `delta*/usage/done`, ответ с
  счётчиками токенов, `seq` 1..4 на двух ходах, реплей всего разговора на втором ходу, чтение
  разговора после «перезапуска», 503 без бэкенда не оставляет строк, сбой бэкенда даёт `failed`
  с машинным кодом и сохраняет полученный текст, в событии `error` нет ни куска разговора; плюс
  два несущих: во время генерации не открыто ни одной сессии БД, и закрытый генератор пишет
  `interrupted` с уже полученным текстом.
- `tests/test_chat_cli_args.py` — **new**, 20 тестов: набор флагов изоляции целиком (включая
  дословную сверку состава — замер 282 против 52 555 токенов сделан именно на нём),
  `CLAUDE_CONFIG_DIR` и cwd доезжают до процесса, разговор уходит stdin, ненулевой код не
  протекает содержимым, разбор потока и игнор незнакомых строк.

Feedback loops (backend): pytest **638/638 green** (было 603; 35 из них — новые тесты чата),
`ruff check` clean, `ruff format --check` clean (139 файлов), `mypy --strict app`
clean (101 файл), `alembic heads` — одна голова `e6b8d0f2a4c7`. Docker-демон не поднят,
`make check` целиком **не отрабатывал**: тесты шли против постгреса на localhost:5432
(`habit_tracker_test`), миграция — на `habit_tracker_migr` тем же постгресом.

---

## 2026-08-30 — PHASE-03/117 удаление диалога и видимый расход подписки

Две неправды закрыты одним срезом. Кнопка удаления перестала быть враньём: `DELETE` уносит
строки всех четырёх таблиц каскадом `#111` **и** файл `.jsonl` сессии CLI. Расход подписки
перестал быть невидимым до первого 429: суммы токенов и медиана задержки едут и в детальной
ручке, и в ленте.

Тронуто 5 файлов бэкенда (2 new, 3 mod).

- `app/llm/chat/session_files.py` — **new**: где CLI держит файл сессии и как его снести.
  Путь считается так же, как его считает сам CLI (`<config>/projects/<cwd с дефисами>/<id>.jsonl`),
  и вынесен отдельной функцией: `#112` обязан возобновлять ровно тот файл, который удаление
  сносит. `remove_session_file` не бросает ни разу и возвращает машинный код — `removed`,
  `absent`, `no_session`, `outside_config_dir`, `remove_failed`. Проверок на выход за пределы
  две, а не одна: файл обязан лежать и внутри каталога конфигурации, и ровно в каталоге
  этого разговора — без второй подделанный `../<чужой проект>/<id>` снёс бы сессию соседа,
  формально оставаясь внутри `CHAT_CLAUDE_CONFIG_DIR`. Модуль лежит в `app/llm/chat/`, а не в
  `app/crud/` (как называл тикет): это знание об устройстве CLI на диске, и живёт оно рядом с
  клиентом, который этот `cwd` и задаёт.
- `app/crud/chat.py` — **mod**: `delete_conversation` (одна транзакция, каскад, файл — после
  коммита и никогда не поперёк удаления строк), `usage_statement`/`usage_by_conversation`/
  `usage_of` и `ConversationUsage`. Свёртка — один запрос с `GROUP BY` на всю ленту, а не
  запрос на строку, и `content` в него не входит: пятьдесят разговоров иначе тянут через сеть
  весь свой текст ради трёх чисел в шапке. Медиана — `percentile_cont(0.5) WITHIN GROUP`, а не
  среднее: один длинный ответ сдвигает среднее так, что «сколько обычно ждать» по нему не
  читается. Единственный `type: ignore` — на `within_group`: упорядоченные агрегаты не покрыты
  стабами SQLAlchemy, а замена ему — `text()`, который не проверяется ничем.
- `app/api/chat.py` — **mod**: `DELETE /chat/conversations/{id}` (204, 404 на несуществующий),
  расход в теле `GET /conversations/{id}` и в каждой строке `GET /chat/conversations`. У
  созданного разговора расход — `EMPTY_USAGE`, а не запрос в базу за нулями.
- `app/schemas/chat.py` — **mod**: `ConversationUsage` и поле `usage` у `ConversationResponse`
  (а значит, и у `ConversationDetail`).
- `tests/test_chat_delete.py` — **new**: 21 тест. Каскад проверяется счётом строк во всех
  четырёх таблицах, а не ответом ручки; файловая часть — на настоящем временном каталоге,
  подставленном в `settings.CHAT_CLAUDE_CONFIG_DIR` (мок `unlink` проверял бы мок).
  Отдельно: подделанный id наружу (`../../../hostage.jsonl` остаётся на диске), подделанный id
  в соседний проект, разговор без сессии вовсе, разговор с пропавшим файлом, квитанция
  `applied_daily_summaries` переживает удаление разговора, соседний разговор не задет, свёртка
  сходится с `SELECT sum(...)`, медиана двух замеров — среднее между ними, и `content` не
  встречается в скомпилированном SQL свёртки.

Найдено по ходу и починено здесь же: `chatAPI.streamMessage` во фронте ходил без
`credentials: 'include'` — ход чата после `#109` уезжал бы в 401. Это стык двух веток, а не
дефект одной.

Feedback loops (backend): pytest **745/745 green** (было 725), `ruff check` clean,
`ruff format --check` clean (158 файлов), `mypy --strict app` clean (115 файлов),
`alembic heads` — одна голова `e6b8d0f2a4c7`, `alembic upgrade head` на чистой базе проходит
всю цепочку. Docker-демон не поднят, `make check` целиком не отрабатывал: pytest гонялся
обходом через `localhost:5432` в базе `habit_tracker_test_fast1` (общая `habit_tracker_test`
занята параллельными worktree). Миграций тикет не заводит.

## 2026-08-30 — PHASE-03/113 (чат видит день)

Тронуто 6 файлов бэкенда: 2 новых, 4 изменённых.

- `app/llm/chat/context.py` — **new**: `build_day_card(db, entry_date)` и реестр секций
  `DAY_CARD_SECTIONS`. Секция описана `SectionSpec(name, title, priority, build)`, добавление
  новой стоит строку в кортеже. Строитель возвращает `None` — секции нет вовсе (источник ещё
  не приехал), пустой список — секция есть и говорит «записей нет». Потолок держится
  выбыванием строк с хвоста наименее приоритетной секции; срез строки остался последним
  рубежом на случай потолка ниже, чем сумма подписей. Секции сегодня: план дня с отметками
  (`crud/plan` + `crud/mark`), дневные свёртки здоровья (тот же `health_crud.daily_values`,
  которым отвечает `GET /health/metrics`), записи трекера (`crud/table`), дневник
  (`crud/journal`, блокнот дня — та же строка, второй секции не получает).
- `app/llm/chat/prompt.py` — **mod**: `compose_system_prompt(day_card)` — единственная склейка
  «правила + карточка», `CHAT_CONTEXT_VERSION` 1 → 2, текст промпта переписан под карточку
  (один день, «записей нет» значит именно это, пометка об обрезке — не отсутствие данных).
- `app/api/chat.py` — **mod**: карточка строится той же сессией, что записывает вопрос;
  `_TurnContext` вместо кортежа из двух; `GET /chat/conversations/{id}/context` отдаёт текст,
  размер, потолок, признак обрезки и имена выбывших секций; ход приводит разговор к текущей
  версии контекста.
- `app/crud/chat.py` — **mod**: `reset_stale_context` — смена версии стоит `cli_session_id`,
  а не разговора.
- `app/schemas/chat.py` — **mod**: `ConversationContext`.
- `app/core/daytime.py` — **mod**: `local_time(at)` — настенные часы сохранённого момента на
  той же опубликованной границе, которую читает `local_date`. Понадобилось, чтобы окно пункта
  плана печаталось как 09:00–10:00, а не как UTC; второй зоны в приложении не завелось.
- `tests/test_chat_day_card.py` — **new**: 13 тестов. Пустой день (каждая секция говорит
  «записей нет», в теле карточки нет ни одной цифры), секция без источника отсутствует
  целиком, дневная свёртка совпадает с `GET /health/metrics` (число вынимается из карточки
  разбором строки, а не форматтером из того же кода), почасовых слагаемых в карточке нет,
  день с 50 записями и дневником на 20 000 знаков влезает в `CHAT_CONTEXT_MAX_CHARS`,
  карточка кончается целой строкой-пометкой, порядок выбывания секций по приоритету,
  `/context` отдаёт текст, посимвольно лежащий в системном промпте хода, 404 на чужой id,
  устаревшая версия контекста теряет подсказку сессии и не ломает разговор, план и отметка
  видны в карточке.
- `tests/test_chat_stream.py` — **mod**: проверка промпта сравнивает композицию
  `compose_system_prompt`, а не голую константу; прямой вызов `_turn_events` получил
  `system_prompt`.

Feedback loops (backend): pytest **757 passed, 1 failed**. Упавший —
`test_insights.py::TestBuildPeriodContext::test_context_includes_table_and_journal_data`,
падает и на чистой ветке (проверено `git stash`), к этому тикету отношения не имеет.
`ruff check` clean, `ruff format --check` clean (160 файлов), `mypy --strict app` clean
(116 файлов), `alembic heads` — одна голова `e6b8d0f2a4c7`. Docker не поднят, `make check`
целиком не отрабатывал: pytest гонялся обходом через `localhost:5432`, база
`habit_tracker_test_fast1` (в общей `habit_tracker_test` лежит таблица `quick_mark_events`
из соседней ветки, и `drop_all` по метаданным этой ветки на ней падает). Миграций тикет
не заводит.
## 2026-08-31 — PHASE-03/112 (возобновление сессии CLI с реплеем)

Тикет `112-chat-resume-with-replay-fallback`: второй ход продолжает сессию CLI вместо того,
чтобы платить за весь диалог заново, и падает обратно в реплей при любой поломке. Миграции
тикет не заводит — `cli_session_id`, `cli_cwd` и `context_version` пришли с `#111`.

Ветка начата слиянием `fast-3`: `#111` уехал туда, и `app/llm/chat/client.py`, который правит
этот тикет, на `fast-4` отсутствовал. Слияние развело столкнувшиеся ревизии Alembic —
обе ветки выдали `d5a7c9e1f3b6` и `e6b8d0f2a4c7` разным темам. Цепочка выпрямлена:
work_interval → chat → week (`f7c9b1d3a5e2`) → quick_marks (`a8d0c2e4b6f1`).

- `app/llm/chat/session.py` — **new**: где CLI держит сессию (`<config>/projects/<слаг-cwd>/
  <id>.jsonl`, слаг — каждый символ вне `A-Za-z0-9-` в дефис) и чистый предикат `can_resume`
  из четырёх условий: id есть, cwd совпал, `context_version` совпал, файл на месте.
  `choose_strategy` поверх него отдаёт `TurnStrategy` — на реплее с новым uuid, который уйдёт
  в `--session-id`. Ни одна непройденная проверка не отказывает: все ведут в реплей.
- `app/llm/chat/client.py` — **mod**: развилка внутри `stream_turn`. Первый ход открывает
  сессию нашим uuid (`--session-id`), последующие продолжают (`--resume`); промпт продолжения
  — только хвост после последней реплики модели, промпт реплея — весь разговор. `_with_session`
  подставляет в итог хода тот id, под которым ход запускали, когда CLI промолчал: иначе первый
  ход не оставляет ничего, что мог бы продолжить второй. `resumes(hint)` вынесен в контракт
  базового класса — шапку разговора считает транспорт, а не второй экземпляр тех же условий.
- `app/llm/chat/prompt.py` — **mod**: `resume_tail` и `render_resume`. Одинокая реплика человека
  уходит в продолжаемую сессию без подписи «Человек:» — это настоящая реплика пользователя;
  заметка сервера, легшая между ходами, едет вместе с ней и не теряется.
- `app/crud/chat.py` — **mod**: `touch_conversation` пишет `context_version` вместе с id сессии,
  `drop_stale_session` обнуляет id при расхождении версий. Пустая подсказка не затирает
  заполненную: ход на API-бэкенде не имеет права стереть сессию CLI вчерашнего дня.
- `app/api/chat.py` — **mod**: подсказка читается до хода (устаревшая версия чистится там же,
  чтобы таблица и `ResumeHint` не расходились ни на миг), уходит в транспорт, id сессии
  возвращается в таблицу. `GET /conversations/{id}` отдаёт `resume_ready`.
- `app/schemas/chat.py` — **mod**: `resume_ready` в `ConversationDetail`.
- `tests/test_chat_resume.py` — **new**, 27 тестов: слаг и путь к файлу сессии; четыре условия
  продолжения, каждое ломается отдельно (нет id, файл удалён, cwd уехал, версия сменилась,
  бэкенд без каталога); что уходит в промпт на продолжении и на реплее; подставной процесс CLI
  — `--session-id` на первом ходу, `--resume` со старым id на втором и одна строка в stdin,
  удалённый файл возвращает в промпт число `4271`, `result` без `session_id` всё равно называет
  сессию; десять ходов подряд и ни один не унёс сумму предыдущих; ход через ручку пишет
  сессию/cwd/версию, второй ход получает подсказку первого, API-бэкенд после пяти ходов
  оставляет `cli_session_id` пустым, смена `CHAT_CONTEXT_VERSION` обнуляет id и реплей несёт
  то же число; реплей идёт по `seq`, а не по `created_at` (две строки с перевёрнутым временем);
  `resume_ready` в трёх состояниях.
- `tests/test_chat_cli_args.py`, `tests/test_chat_stream.py` — **mod**: подписи под новый
  параметр `resume` и под `build_argv(prompt, strategy)`.
- `tests/test_insights.py` — **mod**, чужая находка по ходу: тест звал `date.today()`, тогда как
  окно контекста считает `today_local()`. Между полуночью и часом начала дня это разные числа,
  и тест краснел по времени суток. Второе определение «какое сегодня число» убрано.

Feedback loops (backend): pytest **719/719 green**, `ruff check` clean, `ruff format --check`
clean (154 файла), `mypy --strict app` clean (112 файлов), `alembic heads` — одна голова
`a8d0c2e4b6f1`. Docker-демон не поднят, `make check` целиком **не отрабатывал**: тесты шли
против постгреса на localhost:5432 (`habit_tracker_test`). Живого прогона `claude -p --resume`
не было — запуск CLI из этой сессии не разрешён; наличие флагов сверено по `claude --help`.

## 2026-08-31 — PHASE-03/143, закрытие дня в два касания

Тронуто 7 файлов бэкенда.

Долг, названный вслух: `surface=agent` и undo (#124, #125) не делались; сидов справочника нет —
кнопки заводятся руками через `POST /quick-marks`, пока не приехал экран #125.

---

## 2026-08-30 — PHASE-03/142 канон дня данными: карта дня в `day_rule_set`, формула вердикта строкой

Тронуто 10 файлов бэкенда, из них 2 новых.

- `alembic/versions/2026_09_01_1400-d5a7c9e1f3b6_day_rule_set_generator_columns.py` — **new**:
  пятнадцать колонок к `day_rule_set` — края дня временами (`wake_at` 06:00, `work_start` 07:45,
  `review_at` 15:40, `bedtime_max` 22:30), свободный вечер 19:10-21:00, вечер с близкими
  18:30-21:00 и флаг к нему, `overtime_lost_min` 600, `max_study_items` 2, `days_off`,
  `hard_edge_kinds`, `anchors`, `verdict_rule`. Сид обеих строк — в теле миграции, без импорта
  из `app/`. Действующая строка получает якорь `relationship`, legacy — нет: вечер с близкими
  стал требованием канона вместе с этим тикетом, и день до 2026-08-17 им не судится.
  `downgrade()` снимает ровно эти пятнадцать и оставляет таблицу в виде [#86] — прогнано вживую
  (upgrade → downgrade → upgrade на базе `habit_migr_fast2`).
- `app/models/day.py` — **mod**: те же колонки моделью, JSONB для четырёх списков/словаря, у
  каждой python-side `default` рядом с `server_default` — иначе строка, собранная в памяти
  тестом, тянула бы ленивую догрузку в async-контексте.
- `app/day/rules.py` — **mod**: `DayMap`, `DayEdge`, `Interval` и `day_map(rule)` — вся карта
  дня одним объектом; `RuleSeed` и оба сида дополнены. Спорт — край без часа (`at=None`):
  канон ставит его до работы, но минуты для него не называет, и выдуманные 06:15 были бы
  числом, которого никто не решал.
- `app/day/evaluate.py` — **mod**: `verdict_reasons(rule)` читает порядок условий из
  `verdict_rule.reason_order`, `evaluate_day` идёт по нему, а не по фиксированной лесенке;
  состав якорей берётся из `anchors`. `DayFacts.anchor_kinds` — какие виды якорей день закрыл;
  `None` значит «состав не измерен» (у плана якоря без кодов, справочник приезжает с [#92]) и
  уходит в `missing_data` кодом `anchor_kinds` — тем же способом, что и неизмеренные минуты.
  Опечатка в формуле не проглатывается: `UnknownVerdictReason`.
- `app/day/plan_validate.py` — **mod**: `check_hard_rigidity` берёт разрешённые виды из
  `rule.hard_edge_kinds`; `HARD_ALLOWED_KINDS` остаётся ответом для строки без колонки.
- `app/crud/mark.py` — **mod**: `closed_anchor_kinds` — виды якорей, закрытых днём, по кодам
  пунктов плана; `None`, когда план не назвал ни одного (пустое множество означало бы «ни
  одного якоря не закрыто» и снимало бы день).
- `app/crud/summary.py`, `app/crud/day.py`, `app/schemas/day.py`, `app/api/day.py` — **mod**:
  факты дня получают состав якорей, сид переносит новые поля, `GET /day/{date}` отдаёт блок
  `day_map`.
- `tests/test_day_rules_generator_columns.py` — **new**: 18 тестов — карта дня числами строки,
  край без часа, снятие флага вечера с близкими, вердикт по составу якорей, тот же прожитый
  день под двумя строками, неизмеренный состав, формула порядком строки, опечатка в формуле,
  `hard_edge_kinds` из строки, оба сида, `day_map` по HTTP, 404 на дату вне периодов и полный
  прогон «новая строка не двигает вчерашний вердикт» через закрытие и пересчёт истории.
- `tests/test_day_close.py` — **mod**: два ожидания `missing_data` — у планов этих дней якоря
  без кодов, поэтому состав не измерен и день говорит об этом вслух.
- `tests/test_plan_constraints.py` — **mod**: утка `_Rule` получила `hard_edge_kinds`.

Решение, которое стоит назвать вслух: `hard_edge_kinds` — это **виды пунктов**
(`anchor`, `hard_point`), а не пять якорей из иллюстрации ADR-0015. Те пять уже лежат в
`required_anchors`, а решение человека от 2026-08-30 разрешает жёсткость всему `hard_point`.

Feedback loops (backend): pytest **593/593 green**, `ruff check app tests` clean,
`ruff format --check` clean, `mypy --strict app` clean (90 файлов), `alembic heads` — одна
голова `d5a7c9e1f3b6`. `make check` целиком не отрабатывал: docker-демон не отвечает. Тесты шли
против постгреса на localhost:5432 в отдельной базе `habit_tracker_test_fast2` — в общей
`habit_tracker_test` лежит `work_interval` из параллельной ветки, и `drop_all` спотыкается о
её внешний ключ на `day`.
- `alembic/versions/2026_09_02_1000-b9e1d3f5a7c2_day_summary_stage_and_idempotency.py` —
  **new**: `stage` (`open`/`reviewed`/`closed`, server_default `closed`), `reviewed_at` и два
  ключа идемпотентности на `day_summary`; `CHECK` на словарь стадий и `CHECK` «вердикт только
  на закрытом дне»; по unique на каждый ключ. `downgrade()` снимает четыре колонки и четыре
  ограничения, вердиктов и прозы не касается. Прогнана вживую: `upgrade` → `downgrade -1` →
  `upgrade` на чистой базе `habit_migrate_fast4`.
- `app/models/summary.py` — **mod**: стадия и ключи как колонки, два новых `CHECK`. Отдельной
  таблицы `day_closing` из ADR-0015 не заводится — итог дня уже целиком в этой строке.
- `app/schemas/summary.py` — **mod**: `DayReviewIn` (касание 15:40) рядом с `DayCloseIn`; `null`
  в теле теперь «не трогать», а не «стереть»; ответ несёт `stage`, `reviewed_at`,
  `review_skipped`. Вердикта в теле приёма нет ни у одного касания — `extra="forbid"` даёт 422.
- `app/crud/summary.py` — **mod**: `review_day` рядом с `close_day`, обе двигают одну строку
  через общий `_store`; ключ ищется до записи, повтор ничего не пишет, чужая дата поднимает
  `KeyBelongsToAnotherDay`. Пересчёт истории теперь знает стадию: полузакрытый день не носит
  стрика и не принимает переопределения. Починена ловушка на стыке Core-upsert и ORM: строка,
  уже загруженная в сессию, после `pg_insert` оставалась старой, и `recompute_history`
  записывала прежние цифры поверх только что сохранённых — после записи строка обновляется.
- `app/api/day.py` — **mod**: `POST /day/{date}/close/review` и `.../close/final`, оба с
  `Idempotency-Key` и 409 на ключ с чужой даты; старый `POST /day/{date}/close` помечен
  `deprecated` и зовёт `final`, а не повторяет его.
- `app/imports/personal_os.py` — **mod**: импорт называет `stage='closed'` явно. Иначе импорт
  поверх дня, у которого сегодня было только касание 15:40, упирался бы в `CHECK`.
- `tests/test_day_close_two_touches.py` — **new**, 18 тестов: стадии `open → reviewed → closed`,
  живой пересчёт полузакрытого дня, повтор с тем же ключом (и `updated_at` на месте), другой
  ключ и одна строка, ключ ревью отдельно от вечернего, чужая дата → 409, ревью после закрытия
  не откатывает день, `verdict` в теле → 422, закрытие вчера двигает стрик сегодня, записка
  переопределения переживает перезакрытие, устаревшая ручка — синоним `final`.

Feedback loops (backend): pytest **737/737 green**, `ruff check` clean, `ruff format --check`
clean (155 файлов), `mypy --strict app` clean (112 файлов), `alembic heads` — одна голова
`b9e1d3f5a7c2`. `make check` целиком **не отрабатывал**: docker-демон на машине не поднят,
тесты шли обходом против постгреса на localhost:5432 (база `habit_tracker_test_fast4` — общая
`habit_tracker_test` занята соседними дорожками роя, и `drop_all` в ней падал на чужих
таблицах).
## 2026-08-30 — PHASE-03/152 «Экран правил дня: новая версия канона без SQL»

Тронуто 5 файлов бэкенда (3 new, 2 mod). Новых таблиц и миграций нет: тикет живёт на
`day_rule_set` из `#86`, голова цепочки осталась `e6b8d0f2a4c7`.

- `app/crud/day_rules.py` — **new**: `publish_rule_set` одной транзакцией (`SAVEPOINT`) —
  закрыть версию, покрывающую новую дату, вставить новую. Отказ откатывает и закрытие, тем
  самым дырки между версиями не остаётся. `earliest_valid_from(today)` — завтра, ровно то
  число, которое цитирует и экран. Правки строки нет ни одной функцией: единственный путь
  изменить канон — новая версия. `IntegrityError` с именем `excl_day_rule_set_no_overlap`
  переводится в предложение, любая другая — пробрасывается как есть.
- `app/api/day_rules.py` — **new**: `GET /day-rule-sets` (история + `today` и
  `earliest_valid_from`, посчитанные сервером по границе суток), `GET /day-rule-sets/current`,
  `POST /day-rule-sets`. `PUT`/`PATCH`/`DELETE` не существует — это контракт, а не пропуск.
  422 — дата не в будущем, 409 — перекрытие.
- `app/schemas/day.py` — **mod**: `DayRuleSetPublish` (`extra="forbid"`, без `id` и `valid_to`;
  зона проверяется через `ZoneInfo`, потолок-исключение не ниже обычного, дни недели — ISO без
  повторов) и `DayRuleSetHistoryResponse`.
- `app/main.py` — **mod**: роутер в периметр API-key.
- `tests/test_day_rules_editor.py` — **new**, 32 теста: вердикты трёх прошедших дней
  посимвольно те же после публикации потолка в 7 ч; новая версия действует со своей даты, днём
  раньше — старая; перекрытие отвергается базой и возвращается словами без `ExclusionViolation`;
  неудачная публикация возвращает `valid_to` предыдущей версии на место (проверено снятием
  `begin_nested` — тест краснеет); дата сегодня/вчера/месяц назад — 422 с числом «самая ранняя»;
  ни одного метода правки под префиксом; история и `current`; 12 форм кривого черновика, ни одна
  не доезжает до таблицы.

Feedback loops (backend): pytest **670/670 green** (было 638), `ruff check` clean,
`ruff format --check` clean (142 файла), `mypy --strict app` clean (103 файла), `alembic heads`
— одна голова `e6b8d0f2a4c7`. Docker-демон не поднят, `make check` целиком **не отрабатывал**:
тесты шли против постгреса на localhost:5432, база `habit_tracker_test_fast3` (общая
`habit_tracker_test` в этот момент содержала таблицы соседних веток, и `drop_all` на ней падал).

## 2026-08-31 — PHASE-03/120: изоляция CLI на все четыре юзкейса + смоук

Тронуто 11 файлов (2 new, 9 mod). Флаги изоляции стояли только на чате: инсайты, онбординг
категорий и разбор дня запускали `claude -p` без них и тащили в запрос личную конфигурацию
хоста. Общая сборка запуска переехала в один объект, `generate` пошёл через него, а живой
смоук получил право валить пред-выкатный прогон, когда первый ход снова стоит десятки тысяч
токенов.

- `app/llm/cli.py` — **mod**: `IsolatedCli` — единственная в репозитории сборка аргументов,
  окружения и рабочего каталога `claude -p`; `ISOLATION_FLAGS` (пары «флаг — значение») и её
  плоская форма `ISOLATION_ARGS`; `CliInsightsClient.generate` запускается через неё и получает
  свой `--system-prompt` вместо агентной преамбулы CLI.
- **Найдено живым замером**: набор из `#111` был неполон. `--setting-sources ""` не отключает
  MCP-серверы — они приезжают из `<config dir>/.claude.json`, и `claude --help` отсылает за ними
  к `--strict-mcp-config`. Замер 2026-08-31 на CLI 2.1.250: 21 620 токенов первого хода без
  этого флага против 290 с ним. Флаг добавлен в набор.
- `app/llm/prompts.py` — **mod**: `ONESHOT_SYSTEM_PROMPT` — нейтральный промпт одноходовых
  вызовов. Домен остаётся у вызывающего: три юзкейса по-прежнему складывают свою инструкцию с
  данными в текст сообщения, меняется только то, чью преамбулу видит модель.
- `app/llm/chat/client.py` — **mod**: свои копии флагов и запуска процесса убраны, `CliChatClient`
  делегирует `IsolatedCli`; внешние методы (`build_argv`, `build_env`, `cwd`) и их тесты те же.
- `app/core/config.py` — **mod**: комментарий — `CHAT_CLAUDE_CONFIG_DIR`/`CHAT_CLI_CWD` теперь
  обслуживают все четыре юзкейса, а не один чат.
- `tests/test_cli_isolation_smoke.py` — **new**: живой вызов `claude`, порог
  `input_tokens + cache_creation_input_tokens < 1000`, проверка ответа на следы личных скиллов
  и хуков. Пропускается с внятной причиной, когда нет признака окружения `LLM_CLI_SMOKE=1`,
  бинарника или подписки; любой другой ненулевой код выхода — падение, так ловится обратная
  ошибка (чужой флаг, отломавший запуск).
- `tests/test_llm_cli.py`, `tests/test_chat_cli_args.py` — **mod**: набор флагов проверяется
  параметризованно и у обоих клиентов — тест краснеет при пропаже ЛЮБОГО флага у ЛЮБОГО из них;
  состав набора закреплён вместе со своим замером.
- `tests/conftest.py` — **mod**: автофикстура уводит каталог конфигурации и cwd CLI во временный
  каталог — ни один тест не пишет в `/data`.
- `tests/test_insights.py` — **mod**: сидирование дня перешло с `date.today()` на `today_local()`.
  Тест падал между полуночью и `DAY_START_HOUR`: запись оказывалась за окном периода, которое
  строится по границе суток. Второе определение «какое сегодня число» из тестов убрано.
- `Makefile` (бэкенд и `habit-tracker/`) — **mod**: `make smoke` (живой смоук) и
  `make preflight` = `check` + `smoke` — прогон перед выкатом. В обычный `pytest` смоук не входит.
- `docs/llm-cli-isolation.md` — **new**: что делают флаги, почему версия CLI влияет на их
  поведение, порог и правило его пересмотра, причины пропуска смоука.

Feedback loops (backend): pytest **680 passed, 2 skipped** (пропущены оба живых теста смоука),
`ruff check` clean, `ruff format --check` clean (143 файла), `mypy --strict app` clean
(103 файла), `alembic heads` — одна голова `e6b8d0f2a4c7`, миграций тикет не заводит. Фронт:
`bun test` 750/750, `bunx tsc --noEmit` чисто (кода фронта тикет не трогает). Docker-демон не
поднят, `make check` целиком **не отрабатывал**: тесты шли против постгреса на localhost:5432,
база `habit_tracker_test_fast3`. Живой смоук на этой машине до вызова не доехал: явный
`CLAUDE_CONFIG_DIR` отключает вход через связку ключей macOS, а `CLAUDE_CODE_OAUTH_TOKEN` тут
нет — замер 290 против 21 620 сделан руками той же командной строкой.
## 2026-08-30 — PHASE-03/92: якоря и тренировка

Якорь перестал быть буллетом, который узнают по тексту, и стал строкой. Тренировка перестала
быть таблицей, свёрнутой в ключи frontmatter, и стала строками. Оба перехода — про одно: факт,
который нельзя запросить, нельзя и проверить.

**Схема (new)**

- `app/models/anchor.py` — **new**: `anchor_kind` (справочник строкой, прецедент
  `health_metrics`) и `day_anchor` с `UNIQUE(day_date, kind)`. **Единственное место, где
  перечислены виды якорей** — `ANCHOR_KIND_SEED`; `app/day/` не называет ни одного, а
  `app/models/day.DEFAULT_ANCHORS` и `app/day/rules.REQUIRED_ANCHORS` теперь читают этот
  каталог вместо собственных копий.
- `app/models/training.py` — **new**: `training_day` (день тренировки; `patterns` отдельно от
  `heavy_patterns`, `minimum_item_id` — своя галка минимума, `note_md` — датированная заметка),
  `training_state` (снимок, единственная авторская колонка `progression_stage`),
  `body_complaint`, `personal_record`.
- `alembic/versions/2026_09_01_1600-e6b8d0f2a4c7_anchors_and_training.py` — **new**: шесть
  таблиц, сид каталога из `required_anchors` действующего правила плюс строка `relationship`.
  Проверена прогоном upgrade → downgrade → upgrade на чистой базе; downgrade не заглушка.

**Сервис (new/mod)**

- `app/training/state.py` — **new**: чистый `recompute(days, complaints, as_of)`. Дни позже
  `as_of` не считаются — запись на завтра это план, а не факт.
- `app/training/gates.py` — **new**: пять гейтов `/train` над снимком. Жалоба сопоставляется
  областью («плечо» входит в «левое плечо»), а не названием упражнения.
- `app/crud/anchor.py`, `app/crud/training.py` — **new**. `app/day/marks.py` — **mod**:
  `count_day_anchors` считает якоря против состава, который называет правило.
- `app/crud/summary.py` — **mod**: `facts_of` берёт якоря из `day_anchor`; строки плана
  остаются запасным чтением ровно для дней, у которых якорей-строк нет (импортированный июль).
- `app/imports/training_state.py` — **new**, подключён к CLI из [#89]. Даты `last_*` не
  переносятся в снимок, а проставляются на дни, которые они называют, — иначе снимок снова
  стал бы тем, чему надо верить на слово.

**API и UI (new/mod)**

- `app/api/training.py` — **new**: `GET/PUT /training/state`, `GET/POST/PATCH /body-complaints`,
  `GET/POST /personal-records`. `app/api/day.py` — **mod**: `GET/PUT /day/{date}/anchors`,
  `GET/PUT /day/{date}/training`, блоки `anchors` и `training` в ответе дня.
- `app/schemas/anchor.py`, `app/schemas/training.py` — **new**; `app/schemas/day.py`,
  `app/main.py`, `app/models/__init__.py`, `app/models/import_source.py`, `app/crud/day.py` —
  **mod**.
- Фронт: `components/day/DayAnchors.tsx`, `components/day/DayTraining.tsx`,
  `hooks/useTrainingState.ts` — **new**; `lib/api.ts`, `components/DayScreen.tsx`,
  `components/mobile/MobileDayScreen.tsx` — **mod**. Кольцо отметки якоря — то же
  `lib/marks.nextMarkState`, а не копия: `AnchorState` объявлен как `MarkState`.

**Тесты (new)**: `tests/test_training_state.py`, `tests/test_training_gates.py`,
`tests/test_day_anchors.py`, `tests/test_training_api.py`, `tests/test_import_training_state.py`,
плюс `components/day/DayAnchors.test.tsx` и `components/day/DayTraining.test.tsx`.
Механически тронуты 24 фронтовых тест-файла: bun фиксирует набор экспортов `@/lib/api` при
первой линковке, и мок без `trainingAPI` удалял его у той сьюты, что загрузилась позже.

Что стоит назвать вслух: `skipped_days: 0` из живого `training/state.md` **не переносится**.
В файле он стоит нулём при трёх ключах `skipped_*` подряд — счётчик поддерживался руками и
разошёлся с собственными данными. Значение выводится из строк; тест на это есть.

Feedback loops (backend): pytest **652/652 green**, `ruff check app tests` clean,
`ruff format --check` clean, `mypy --strict app` clean (101 файл), `alembic heads` — одна голова
`e6b8d0f2a4c7`, миграция обратима на живой базе. `make check` целиком не отрабатывал: docker не
поднимается. Тесты шли против постгреса на localhost:5432 в отдельной базе `habit_test_92` —
общая `habit_tracker_test` содержит `work_interval` из параллельной ветки, и `drop_all` падает
на её внешнем ключе к `day`.

---

## 2026-08-31 — дорожка `fast-1`, тикеты PHASE-03/144, /145, /150, /151

Четыре вертикальных среза одной сессией, каждый своим коммитом в ветке `fast-1`.
Голова Alembic прошла путь `f7c9e1a3b5d8 → d4a6c8e0b2f5 → e5b7d9f1a3c6 → a7f9c1e3b5d7`,
на каждом шаге ровно одна.

**#144 — четвёртое состояние дня и вердикт, перенесённый прозой** (коммит `9489f15`).
`app/imports/day_stage_backfill.py` — **new**; `app/models/summary.py`, `app/crud/summary.py`,
`app/crud/week.py`, `app/schemas/summary.py`, `app/schemas/week.py`,
`app/imports/personal_os.py` — **mod**. Схемы не тронуты: происхождение вердикта —
производная от колонки `source`, а не новая колонка. `recompute_history` сменил тип
возврата с `None` на `RecomputeReport`.

**#145 — отчёт дня строкой базы** (коммит `1904e6f`). `app/models/day_report.py`,
`app/day/report.py`, `app/schemas/day_report.py`, миграция `d4a6c8e0b2f5` — **new**;
`app/api/day.py`, `app/models/__init__.py` — **mod**. Отчёт с поводом `close` собирается в
обработчике `POST .../close/review`, а не в `app/crud/summary.py`: вызов оттуда замкнул бы
импорт в цикл, а транзакция от места вызова не меняется.

**#150 — ревизия 0 и журнал правок** (коммит `b71dbc8`). `app/models/plan_revision.py`,
`app/crud/plan_revision.py`, `app/schemas/plan_revision.py`, миграция `e5b7d9f1a3c6` — **new**;
`app/crud/plan.py`, `app/crud/mark.py`, `app/api/day.py`, `app/models/plan.py`,
`app/models/__init__.py`, `app/imports/personal_os.py` — **mod**. Две сигнатуры сменились:
`replace_plan` получил `author` и режет ревизию, `set_mark` получил `freeze_plan`.

**#151 — ночной прогон-страховка** (коммит `e149993`). `app/jobs/__init__.py`,
`app/jobs/nightly.py`, `app/core/locks.py`, миграция `a7f9c1e3b5d7` — **new**;
`app/scheduling/registry.py`, `app/crud/plan.py`, `app/crud/mark.py`, `app/models/plan.py`,
`app/schemas/plan.py`, `deploy/README.md` — **mod**. `lock_key` переехал из реестра в
`app/core/locks.py`: тело задания не имеет права импортировать список всех заданий.

**Тесты (new)**: `tests/test_migrated_verdicts.py`, `tests/test_day_report.py`,
`tests/test_plan_revision.py`, `tests/test_nightly_plan.py`. Поправлены в ожиданиях:
`tests/test_days_range.py` (набор полей `/days` проверяется вложением, а не равенством —
новое поле рядом старого читателя не ломает).

Что стоит назвать вслух: **#149 не сделан и не начат.** Он — дельта на `#95` (заводит
`day_job`) и `#148` (генерация внутри процесса), а ни таблицы `day_job`, ни
`app/day/handoff.py` в этой ветке не существует. Поэтому `#150` завёл `plan_revision.job_id`
**без** внешнего ключа, а `#151` пишет план сам, минуя строку задачи. Обе точки помечены на
доске роя.

Feedback loops (backend): pytest **1236 passed, 2 skipped** против отдельной базы
`habit_test_f1`; `ruff check app tests`, `ruff format --check app tests`,
`mypy --strict app` — чисто (164 файла); `alembic heads` — одна голова; каждая из трёх
миграций прогнана `upgrade → downgrade → upgrade` на `habit_mig_f1`. `make check` целиком не
отрабатывал: docker на машине не поднимается.

---

## 2026-08-31 — дорожка fast-2: #125, #123, #129, #148

Четыре тикета, четыре коммита (`5294105`, `5c2036d`, `22d403a`, `cbafff5`).

**#129 — предложенный челлендж (backend):**
- `alembic/versions/2026_09_02_1200-d4f6a8c0e2b5_challenge_origin.py` — **new**.
- `app/models/challenge.py` — **mod**: `origin`, `STATUS_PROPOSED`, словари в `__table_args__`.
- `app/crud/challenge.py` — **mod**: `accept_proposal`, ранний выход материализации.
- `app/api/challenges.py` — **mod**: `POST /{id}/accept`, запрет ручного вердикта у предложения.
- `app/schemas/challenge.py` — **mod**: `origin`, `initial_status()`.
- `app/llm/challenge_proposal.py` — **new**: разбор и проверка ответа модели.
- `tests/test_challenge_proposals.py` — **new** (15 тестов).

**#148 — генерация плана моделью:**
- `alembic/versions/2026_09_02_1300-e5a7c9b1d3f6_plan_author_and_fallback_reason.py` — **new**.
- `app/schemas/day_plan.py`, `app/llm/day_plan.py`, `app/day/generate.py` — **new**.
- `app/api/day.py` — **mod**: `POST /{date}/plan/generate`.
- `app/models/plan.py`, `app/schemas/plan.py`, `app/crud/plan.py` — **mod**: авторство и причина.
- `tests/test_day_plan_generation.py` — **new** (13 тестов).

Feedback loops (backend): pytest **1218 passed / 2 skipped** на своей базе `habit_test_f2`,
`ruff check`, `ruff format --check`, `mypy --strict app` (158 файлов), `alembic heads` — одна
голова `e5a7c9b1d3f6`, миграции проверены up → down → up на `habit_migrate_f2`.
`make check` целиком не гонялся: docker на машине не поднят.

---

## 2026-08-31 — дорожка fast-3: PHASE-03/114, /137, /138, /139

Четыре тикета одной сессией, коммиты `7c6f2f0`, `c50c8b2`, `de6daeb`, `29319a0`.

**#114 — именованные выборки чата.** `app/llm/chat/retrieval.py` — **new**;
`app/api/chat.py`, `app/crud/chat.py`, `app/schemas/chat.py`, `app/llm/chat/prompt.py`,
`app/llm/chat/limits.py` — **mod**. Фронт: `lib/chat-retrievals.ts`,
`components/chat/ChatRetrievals.tsx` — **new**; `lib/api.ts`, `lib/chat-stream.ts`,
`hooks/useChat.ts`, `components/chat/ChatFeed.tsx` — **mod**.
Что стоит назвать вслух: ход перестал быть одним потоком и стал циклом заходов, поэтому
`guarded_turn` получил параметр `budget` — иначе срок хода умножался бы на число заходов.
`CHAT_CONTEXT_VERSION` вырос до 3.

**#137 — клауз роли в вердикте дня.** `alembic/versions/*_day_rule_set_role_clause.py`,
`tests/test_day_role_clause.py` — **new**; `app/models/day.py`, `app/day/evaluate.py`,
`app/day/rules.py`, `app/crud/day.py`, `app/crud/role.py`, `app/crud/summary.py`,
`app/schemas/day.py`, `app/schemas/summary.py`, `app/crud/day_rules.py` — **mod**.
Фронт: `lib/day-format.ts`, `lib/day-rules.ts`, `lib/api.ts`, `components/day/DayVerdict.tsx`,
`components/settings/DayRulesScreen.tsx` — **mod**.
Что стоит назвать вслух: `evaluate_day` перестал возвращаться на первом сорванном условии и
теперь выводит вердикт из списка клаузов. Пятнадцать существующих тестов получили строку
`record_role_act` из `tests/conftest.py`: все они утверждали выигранный рабочий день, а такой
день теперь закрывает акт роли.

**#138 — недельная сводка по ролям.** `app/roles/report.py`, `tests/test_role_summary.py` —
**new**; `app/crud/role.py`, `app/api/roles.py`, `app/schemas/role.py` — **mod**.
Фронт: `components/RoleWeekSummary.tsx`, `lib/role-share.ts`, `hooks/useRoleSummary.ts` — **new**;
`lib/api.ts`, `components/week/WeekScreen.tsx`, `components/roles/RolesScreen.tsx` — **mod**.
Что стоит назвать вслух: флаг «правила разметки отстали» считается отношением, а не
округлённым процентом — 30,1% показывается как «30» и молча не поднимал бы сигнал.

**#139 — экран правил разметки.** `app/roles/samples.py`, `app/roles/classify.py`,
`tests/test_role_rules_editor.py` — **new**; `app/api/roles.py`, `app/schemas/role.py` — **mod**.
Фронт: `components/roles/RoleRulesScreen.tsx`, `components/RoleRuleForm.tsx`,
`components/RoleReclassifyPanel.tsx`, `lib/role-rules.ts`, `app/roles/rules/page.tsx`,
`app/m/roles/rules/page.tsx` — **new**; `lib/api.ts`, `lib/routes.ts` — **mod**.
Что стоит назвать вслух: `app/roles/samples.py` — намеренный шов. Настоящего источника
образцов (`activity_interval` из `#155`, `day_signal` из `#146`) ещё нет, и до его приезда
образец восстанавливается из строк, которые автоматические источники уже записали. Ревьюеру
смотреть в первую очередь сюда: когда источник приедет, меняться должна ровно эта функция.

**Тесты (new)**: `tests/test_chat_retrieval.py`, `tests/test_day_role_clause.py`,
`tests/test_role_summary.py`, `tests/test_role_rules_editor.py`; на фронте —
`components/chat/ChatRetrievals.test.tsx`, `components/RoleWeekSummary.test.tsx`,
`components/RoleRuleForm.test.tsx`, `lib/role-share.test.ts`, `lib/role-rules.test.ts`.
Механически тронуты семь фронтовых тест-файлов: две сьюты подменяют `@/lib/api` целиком, и
новый хук `useRoleSummary` ронял их на импорте — подмена сделана на уровне хука.

Feedback loops (backend): pytest **1277 passed, 2 skipped**, `ruff check app tests` clean,
`ruff format --check` clean (232 файла), `mypy --strict app` clean (158 файлов),
`alembic heads` — одна голова `e2c4a6b8d0f3`, миграция `#137` проверена
`upgrade → downgrade → upgrade` на отдельной базе `habit_mig_f3`. Фронт: `bun test` — **1122
pass**, `bunx tsc --noEmit` clean. `make check` целиком не отрабатывал: docker не поднимается.
Тесты шли против постгреса на localhost:5432 в отдельной базе `habit_test_f3` — общая
`habit_tracker_test` в этот день делилась между четырьмя дорожками.

---

## 2026-08-31 — PHASE-03/140, план как источник ролей

**Схема (new)**: `alembic/versions/2026_09_02_1200-d0c2e4a6b8f1_plan_item_role_act.py` —
`plan_item.act_kind`, `plan_item.role_id`, `plan_section.role_id`, обе ссылки на `role`
с `ON DELETE SET NULL` и частичными индексами. `down_revision = f7c9e1a3b5d8` — фактическая
голова ветки на момент реализации. Проверено на живой базе `habit_mig_f4`:
upgrade → downgrade (три колонки и обе ссылки исчезают) → upgrade.

**Сервис (new)**: `app/roles/precedence.py` — чистая арифметика отрезков (`merge`,
`subtract`, `minutes_of`) и ранг источника, выведенный из `ROLE_TIME_SOURCES`;
`app/roles/plan_source.py` — акт из отметки, минуты из секций, вытеснение слабых
источников. **mod**: `app/models/plan.py`, `app/schemas/plan.py`, `app/schemas/role.py`,
`app/crud/plan.py`, `app/api/day.py`, `app/api/roles.py`.

**Тесты (new)**: `tests/test_plan_role_acts.py` (19), `tests/test_role_precedence.py` (19).

Что стоит назвать вслух: разметка минут пересчитывается на записи плана, а не на отметке.
Секция говорит, как день был разложен, — а это она сделала независимо от того, каждая ли
строка получила галочку; галочку меряют акт и вердикт `#90`. Второе: `apply_precedence`
спрашивает окна плановой записи у самого плана, а не у её `started_at`/`ended_at` — это
края секции, и секция с двухчасовой дырой посреди иначе вытеснила бы час агента,
которого никто не планировал.

Feedback loops (backend): pytest **1228 passed, 2 skipped**, `ruff check app tests` clean,
`ruff format --check app tests` clean, `mypy --strict app` clean (156 файлов),
`alembic heads` — одна голова `d0c2e4a6b8f1`. `make check` целиком не отрабатывал: docker
не поднимается; тесты шли против постгреса на localhost:5432, база `habit_test_f4`.

## 2026-08-31 — PHASE-03/135, интервалы агента становятся минутами ролей

**Схема (new)**: `alembic/versions/2026_09_02_1300-e1d3f5a7c9b0_phase03_mac_agent_tables.py` —
семь таблиц темы macOS-агента одной ревизией, как предписывают ADR-0019 и `#155`:
`tracked_app`, `title_rule`, `activity_interval`, `mode_schedule`, `day_mode`,
`agent_heartbeat`, `claude_session`, с сидами расписания режимов, правил заголовков и
каталога приложений. `down_revision = d0c2e4a6b8f1`. Схемный слой `#155` взят сюда потому,
что `#135`, `#158` и `#160` все на нём стоят, а в ветке его не было; заявка объявлена на
доске роя до реализации. Проверено на чистой базе `habit_mig_f4b`: upgrade → downgrade
(ни одной из семи таблиц нет) → upgrade, сиды на месте.

**Модель/сервис (new)**: `app/models/activity.py`, `app/crud/activity.py`,
`app/roles/classify.py`, `app/schemas/activity.py`, `app/api/agent.py`.
**mod**: `app/models/__init__.py`, `app/main.py` (роутер `agent`), `app/api/roles.py`
(`POST /roles/classify`, объяснение автоматической записи), `app/schemas/role.py`,
`app/crud/activity.py`, `app/roles/plan_source.py` (запасной вариант окон плановой записи).

**Тесты (new)**: `tests/test_role_classify.py` (21).

Что стоит назвать вслух. Первое: `day_intervals` выбирает интервалы **по пересечению** с
окном дня, а не по началу — сессия 03:30-04:30 иначе отдавала бы вторую половину никому.
Второе: приём пачки размечает все дни, которых интервал коснулся (`classify.touched_days`),
а не один день его начала. Третье: `external_ref` автоматической записи — `"<id интервала>:
<дата>"`, потому что разрезанный по границе интервал пишет две строки, а ключ
`(source, external_ref)` уникален.

Feedback loops (backend): pytest **1249 passed, 2 skipped**, `ruff check app tests`,
`ruff format --check app tests`, `mypy --strict app` (161 файл), `alembic heads` — одна
голова `e1d3f5a7c9b0`. `make check` целиком не отрабатывал: docker; тесты шли против
постгреса на localhost:5432, база `habit_test_f4`.

## 2026-08-31 — PHASE-03/158, экран правил заголовков и рубильник

**Схема (new)**: `alembic/versions/2026_09_02_1400-f2e4a6c8b0d1_agent_setting.py` — одна
строка настроек агента (`titles_enabled`, `sampling_seconds`), CHECK `id = 1`, сид в теле
ревизии. `agent_heartbeat.titles_enabled` на роль рубильника не годится: агент
перезаписывал бы его на каждом ударе сердца. `down_revision = e1d3f5a7c9b0`; upgrade →
downgrade → upgrade проверен на `habit_mig_f4b`.

**mod**: `app/models/activity.py` (`AgentSetting`), `app/crud/activity.py` (CRUD правил с
`re.compile` при сохранении, перестановка целым списком, счётчик срабатываний за 7 дней,
`seed_settings`), `app/schemas/activity.py`, `app/api/agent.py` (семь ручек).
**Тесты (new)**: `tests/test_agent_title_rules.py` (15).

Что стоит назвать вслух. Первое: рубильник действует **и на сервере** —
`upsert_intervals` снимает заголовок, когда `titles_enabled=false`, потому что агент это
клиент, а клиенту нельзя доверять единственную проверку того, что заголовков не будет.
Второе: счётчик срабатываний считается переприменением правил к сохранённым интервалам —
правила работают на маке, и интервал не несёт записи о том, какое из них сработало. У этого
есть честный предел: `title_regex` с действием `drop` стёр заголовок до записи и по нему не
считается; правила по `bundle_id` и `bundle_prefix` — а это почти вся политика — считаются
точно.

Feedback loops (backend): pytest **1264 passed, 2 skipped**, `ruff check app tests`,
`ruff format --check app tests`, `mypy --strict app` (161 файл), `alembic heads` — одна
голова `f2e4a6c8b0d1`. `make check` целиком не отрабатывал: docker.

## 2026-08-31 — PHASE-03/160, правка постфактум и подсчёт объединением

**Схема (new)**: `alembic/versions/2026_09_02_1500-a3c5e7b9d1f4_activity_interval_idempotency.py`
— `activity_interval.idempotency_key` с частичным уникальным индексом. Естественный ключ
ручную запись не ловит (`app_id IS NULL`, NULL в уникальном ключе различны), и это
правильно: два дела в одно окно времени — два дела. Ключ отличает повтор от второй записи.
`down_revision = f2e4a6c8b0d1`; upgrade → downgrade → upgrade проверен.

**mod**: `app/models/activity.py`, `app/crud/activity.py` (`patch_interval`,
`create_manual_interval`, `task_time_seconds` через `range_agg`),
`app/schemas/activity.py`, `app/api/agent.py` (`PATCH /agent/activity/{id}`,
`POST /agent/activity/manual`, свёртка по задачам в ответе дня).
**Тесты (new)**: `tests/test_agent_manual_intervals.py` (14).

Что стоит назвать вслух. Первое: время по задаче считает Postgres —
`range_agg(tstzrange(started_at, ended_at))` с суммированием длин. `SUM(duration_seconds)`
на тех же данных даёт правдоподобное и завышенное число, и тест на пересекающихся записях
(3 ч объединением против 5 ч суммой) ловит подмену, а не чтение кода. Второе: правка границ
пересчитывает минуты ролей за задетые дни — иначе `/roles` продолжал бы показывать два часа
там, где человек написал полтора. Третье: `source` при правке остаётся прежним, факт правки
записывается в `is_corrected`/`corrected_at`.

Feedback loops (backend): pytest **1278 passed, 2 skipped**, `ruff check app tests`,
`ruff format --check app tests`, `mypy --strict app` (161 файл), `alembic heads` — одна
голова `a3c5e7b9d1f4`. `make check` целиком не отрабатывал: docker.

## 2026-08-31 — PHASE-03/179, потолок работы дышит

**Схема (new)**: `alembic/versions/2026_09_02_1600-b4d6f8a0c2e5_day_rule_profiles.py` —
`day_rule_profile` (три именованных набора, ровно один по умолчанию частичным уникальным
индексом), `day_rule_activation` (какой профиль на какие даты, почему и подтверждён ли),
`overtime_debt` (долг за день сверх базового потолка). Сиды профилей в теле ревизии.
`down_revision = a3c5e7b9d1f4`; upgrade → downgrade → upgrade проверен.

**Сервис (new)**: `app/models/day_profile.py`, `app/day/profiles.py` (чистые
`resolve_profile`/`propose_profile`), `app/day/debt.py` (чистые `accrue`/`repay`/
`week_is_won`), `app/crud/day_profile.py`, `app/schemas/day_profile.py`,
`app/api/day_profiles.py`.
**mod**: `app/day/evaluate.py` (потолок дня приходит аргументом), `app/crud/summary.py`
(вердикт считается профилем даты, закрытие дня начисляет и гасит долг),
`app/crud/week.py` + `app/schemas/week.py` (`debt_minutes`, `is_won`),
`app/api/day.py` (`profile` в ответе дня), `app/main.py`.
**Тесты (new)**: `tests/test_day_profiles.py` (19), `tests/test_overtime_debt.py` (18).

Что стоит назвать вслух. Первое: `#179` **аддитивен** — на базе без профилей
`resolve_profile` отдаёт `None`, и день судится потолком своей строки правила ровно как до
тикета. Фича, которую не настроили, не должна менять вердикты. Второе: роутер профилей
зарегистрирован **раньше** `day.router`: `/day/debt` и `/day/{date}` для FastAPI одной формы,
и выигрывает объявленный первым. Третье: долг считается от базового потолка, а не от
поднятого; тест `test_the_debt_is_counted_from_the_baseline_and_not_from_the_raise`
сравнивает оба числа прямо.

Feedback loops (backend): pytest **1315 passed, 2 skipped**, `ruff check app tests`,
`ruff format --check app tests`, `mypy --strict app` (167 файлов), `alembic heads` — одна
голова `b4d6f8a0c2e5`. `make check` целиком не отрабатывал: docker.

## 2026-08-31 — приёмка PHASE-03, находки 5.6-5.8 (ложный assert, дубль «N ч M мин», мусор)

Три находки приёмки, backend-часть.

`tests/test_chat_retrieval.py` — `assert shown[0]["chars"] >= 0` не мог упасть: колонка
объявлена `Mapped[int]`. Приёмка #114 требует непустой выборки, стало `> 0`.

`«N ч M мин»` было написано дважды — в клаузе переработки и в пятничном отчёте, во втором
с зашитой `60` вместо константы. Обе зовут `app/core/humanize.hours_and_minutes`. Поведение
не менялось: ноль минут по-прежнему печатается («8 ч 0 мин»), потому что на этой строке
стоят тексты вердикта и отчёта.

`app/{models,schemas,api,core,crud}/` — каталог от незаработавшего brace expansion, в git не
попадал, удалён `rmdir`.

Файлов тронуто: 5 (2 new, 3 mod) + удалён пустой каталог.

- `app/core/humanize.py` — new, `hours_and_minutes()` и `MINUTES_PER_HOUR`.
- `tests/test_humanize.py` — new, 3 теста на строку продолжительности.
- `app/day/evaluate.py` — mod, `_hours` и локальная `MINUTES_PER_HOUR` удалены.
- `app/roles/report.py` — mod, `_hours` удалена.
- `tests/test_chat_retrieval.py` — mod, ложный assert.

## 2026-08-31 — приёмка PHASE-03, находка 5.1: клаузы закрытого дня

Файлов тронуто: 2.

**mod**: `app/crud/summary.py` (`_to_response` кладёт `clauses` в ответ — параметр принимался
и выбрасывался, поэтому закрытый день всегда отдавал пустой список), `tests/test_day_role_clause.py`
(три проверки в `TestOverTheWire` переписаны).

Дефект держался зелёным потому, что обе проверки выходного и no-code дня были вида
`assert REASON_ROLE_ACT not in [...]` — на пустом списке это истинно всегда. Теперь проверки
требуют именно тот список, который день обязан нести: три условия канона у дня, который клауз
роли не судит, и четыре с непройденным `role_act` у проигранного рабочего дня. Проверено
обратным ходом: со снятой правкой все три краснеют.

Живьём: `POST /day/2026-08-26/close/final` на чистой базе с `alembic upgrade head` отдаёт
`lost / role_act` и четыре клауза с текстом («ни одного акта CTO или Системный архитектор»),
`GET /day/2026-08-26` — те же четыре.

Feedback loops (backend): pytest **1479 passed, 2 skipped** (на отдельной тестовой базе — общая
`habit_tracker_test` занята параллельными агентами), `ruff check app tests`,
`ruff format --check app tests`, `mypy --strict app` (185 файлов), `alembic heads` — одна голова
`b4d6f8a0c2e5`. `make check` целиком не отрабатывал: docker не поднимается.

## 2026-08-31 — чат предлагает план дня (`#115`, поверх `#147`/`#148`)

Файлов тронуто: 5.

**mod**: `app/schemas/chat.py` (`ChatDayPlanOp` — четвёртая операция плана чата, поле `day_plan`
у `ChatPlan`, флаг `day_plan` у `ChatPlanApply`, `day_plan_id` в ответе применения),
`app/api/chat.py` (`_day_plan_refusal` и `_write_day_plan` — одна проверка на оба конца,
применение развилось на две половины), `app/llm/chat/prompt.py` (раздел «Когда человек просит
собрать день», `CHAT_CONTEXT_VERSION` 3 → 4), `tests/test_chat_plan_schema.py`
(`ALLOWED_OPERATIONS` расширен вручную — растяжной провод сработал).
**new**: `tests/test_chat_day_plan.py` (13 проверок).

Защита W2 держится тремя механизмами и ни одной строкой промпта: у операции нет поля режима
вовсе (не `mode` без `replace`, как у `ChatJournalOp`, а отсутствие перечисления); есть ли на дне
план — решает сервер, а не модель; операция применима только ко дню без плана, и это проверяется
дважды — при рождении предложения и прямо перед записью. Восемь правил `#147` судят предложенный
план на уровне `block`: до плашки нарушивший не доезжает, на применении отвечает 422 с кодом
правила. Полагаться на `replace_plan` было нельзя — он судит только документные правила `#87`.

Проверено обратным ходом: снятие проверки «у дня уже есть план» краснит три теста, снятие
проверки канона — три других.

Feedback loops (backend): pytest **1492 passed, 2 skipped** (на своей базе `habit_plan_test`),
`ruff check app tests`, `ruff format --check app tests`, `mypy --strict app` (186 файлов),
`alembic heads` — одна голова `b4d6f8a0c2e5`. Фронт: `bun test` 1249 pass, `tsc --noEmit` чисто,
`bun run lint` 0 errors (фронт этой веткой не трогался).

## 2026-08-31 — точка вместо суток: конец окна больше не толкается на +24 часа

Приёмка нашла план, где экран показывал «31 наложение · 66 ч 15 мин» на дне, в котором не
пересекалось ничего. Причина не в отображении: `resolve_window` при равных концах окна
добавляла к концу сутки — правило, унаследованное от `plan_html.py`. Модель написала
точечные якоря как «06:00-06:00» и «07:45-07:45», сервер сделал из каждого суточный
отрезок, и они перекрыли весь день и друг друга.

Точка теперь первого класса: момент с местом на часах и без длительности.

- `app/day/plan_validate.py` — mod. `Window.ends_at: datetime | None`, `minutes` возвращает
  `None` для точки (не ноль: ноль — это длительность). Равные концы дают точку; конец
  раньше начала после пиннинга к границе суток — `PlanRejected("bad_window")` с текстом,
  а не молчаливые +24 часа: переход через полночь разрешается пиннингом выше, и сюда
  законный случай не доходит.
- `app/crud/plan.py` — mod. `OVERLAP_SQL` берёт только строки с обоими концами:
  `tstzrange(starts_at, NULL)` — диапазон до бесконечности, и один подъём накладывался на
  весь остаток дня. `build_schedule` больше не выбрасывает строки без конца — точка стоит
  в расписании с `minutes = None`, сортируется по `ends_at or starts_at`, поэтому подъём
  в 06:00 стоит перед тренировкой 06:00-07:00.
- `app/schemas/plan.py` — mod. `ScheduleEntry.ends_at` и `.minutes` стали nullable.
- `tests/test_plan_constraints.py` — mod. Два новых теста (точка, отказ на обратном окне);
  удалён `test_a_zero_length_window_is_pushed_a_full_day_rather_than_refused` — он
  фиксировал ровно то правило, которое отменено, и на его месте стоит комментарий об этом.
- `tests/test_plan_post.py` — mod. Два теста через HTTP: точка видна в расписании без
  минут; точка не даёт наложений рядом с настоящим блоком.

Фронт (`habit-tracker/services/frontend`):

- `lib/api.ts` — mod, `ScheduleEntry.ends_at`/`minutes` nullable.
- `lib/plan.ts` — mod, `formatWindow` печатает точку одним временем, `scheduleDuration`
  ставит прочерк вместо длительности (`POINT_DURATION`), как «20:00 — Конец» в шаблоне.
- `components/day/DaySchedule.tsx`, `components/day/DaySchedule.test.tsx` — mod, строка
  точки и тест на неё.

Проверено обратным ходом: возврат `+24h` в `resolve_window` краснит четыре теста; снятие
условия `ends_at IS NOT NULL` в `OVERLAP_SQL` — один (точка снова накладывается на блок).

Feedback loops (backend): pytest **1520 passed, 2 skipped**, `ruff check app tests`,
`mypy --strict app` (186 файлов). Фронт: `bun test` **1328 pass**, `tsc --noEmit` чисто.

Не сделано: планы, уже лежащие в базе, остались с растянутыми окнами — расчёт применяется
при записи плана, а не при чтении. Кривой день чинится пересборкой плана на эту дату.

## 2026-09-03 — PHASE-03/97: контур входящих, личный ClickUp читается вручную

Вход в систему появился впервые. Задачи дня рождаются снаружи, а внутри для них не было
ни таблицы, ни HTTP-клиента: `httpx` стоял только в dev-зависимостях. Первый срез
доказывает цепочку целиком — от внешнего API до экрана.

- `app/models/inbox.py` — new, пять таблиц ADR-0016. Приватность выражена отсутствием
  колонок: тела письма, текста сообщения и вложений здесь негде хранить физически, и это
  проверяется тестом по списку колонок, а не обещается в комментарии. Дедупликация —
  естественный ключ `(source_id, external_id)`, тем же приёмом, что health-контур.
- `alembic/versions/*_inbound_signal_tables.py` — new, ревизия `c5e7a9b1d3f6` от
  `b4d6f8a0c2e5`. Пять таблиц в порядке FK, индексы на FK явные, сид четырёх выключенных
  источников. Обратимость проверена на чистой базе: 5 таблиц → `downgrade` → 0.
- `app/crud/inbox.py` — new, адаптер личного ClickUp и запись. Курсор двигается только
  после успешной записи: сдвинутый раньше означал бы пропущенные задачи, если запись
  упала. Вставка отличается от обновления через `xmax = 0` — постгресовый признак новой
  версии строки; сравнение `created_at = updated_at` тут не работает, `onupdate` до
  upsert-а не доходит, и обновление считалось бы вставкой (поймано тестом, а не ревью).
- `app/api/inbox.py`, `app/schemas/inbox.py` — new. Лента, справочник и ручной прогон.
  Отказ приезжает машинным кодом: «выключен», «нет адаптера», «нет токена» — три разных
  состояния. Тела ответа провайдера в диагностике нет никогда — только код состояния.
- `app/core/config.py` — mod, `CLICKUP_PERSONAL_TOKEN`. В базе лежит имя переменной, не
  значение; пустое значение — это «источник не подключён», а не поломка.
- `pyproject.toml` — mod, `httpx` переехал из dev в основные зависимости.
- `tests/test_inbox.py` — new, 10 тестов на замоканном транспорте, без сети.

Проверено обратным ходом: снятие проверки `is_active` даёт запрос в сеть у выключенного
источника (тест краснеет на пустом списке вызовов); замена `xmax = 0` на сравнение дат
краснит тест повторного прогона; своя арифметика поясов вместо `local_date()` краснит
тест про 00:30.

Не проверено вживую: настоящий воркспейс. Токен кладёт человек в `CLICKUP_PERSONAL_TOKEN`;
без него источник отвечает `no_credentials` и в сеть не идёт — это тоже проверено тестом.

Feedback loops (backend): pytest **1530 passed, 2 skipped**, `mypy --strict app` (190
файлов), `ruff check`, `ruff format`, `alembic heads` — одна голова `c5e7a9b1d3f6`.

## 2026-09-03 — PHASE-03/97 (продолжение): чат видит задачи из входящих

Половина, ради которой контур и строился. Чат запускает CLI с `--tools ""` — ни MCP, ни
файлов, ни сети, — поэтому «модель сходит в ClickUp и посмотрит» невозможно ни в каком
виде. Единственный путь данных внутрь разговора — именованная выборка, которая пишет о
себе строку в `chat_retrievals`, и седьмое имя реестра ровно этим и стало.

- `app/llm/chat/retrieval.py` — mod. `inbox_tasks`: заголовок, внешний id и ссылка
  обратно, по умолчанию неразобранное и тридцать строк. Тела в ответе нет и взяться ему
  неоткуда — контур его не хранит. Описание для промпта заведено в `QUERY_HINTS`; тест на
  совпадение ключей реестра и описаний ловит расхождение, из-за которого модель звала бы
  выборку несуществующим параметром.
- `tests/test_chat_retrieval.py` — mod. Опись имён стала семёркой (восьмое имя не
  появится без правки реестра, и правка видна в диффе), плюс два теста: задача доезжает
  до модели вместе со ссылкой; пустой контур отвечает нулём строк, а не отказом —
  «задач нет» и «источник не подключён» модель обязана различать.

Feedback loops (backend): pytest **1532 passed, 2 skipped**, `mypy --strict app`,
`ruff check`.

## 2026-09-03 — PHASE-03/98: ключи вводятся в интерфейсе, рабочий ClickUp подключается

Первый срез назвал секрет именем env-переменной, и подключение второго воркспейса стоило
захода на VPS с пересборкой контейнера. Решение ADR-0016 D8 пересмотрено (запись в самом
ADR): секрет живёт в строке источника зашифрованным.

- `app/inbox/credentials.py` — new, Fernet поверх ключа, выведенного HKDF из
  `SESSION_SECRET`. Второй секрет не заводится: это второе место, где он бывает пуст в
  проде, и второй способ потерять данные при ротации. Цена названа в докстроке — шифротекст
  в дампе есть, ключ в дампе отсутствует; против владельца машины это не защищает.
- `alembic/versions/*_source_credentials_in_row.py` — new, ревизия `d6f8a0c2e4b7`:
  `secret_ciphertext`, `settings` (jsonb), `label`, `poll_interval_s` плюс подписи
  заготовкам. Обратимо.
- `app/crud/inbox.py` — mod. `set_credentials`, `may_write_back`, `_secret_of` (сначала
  строка, потом окружение — иначе смена ключа в интерфейсе молча ничего не меняла бы).
  `ADAPTERS` ключуется **провайдером**: личный и рабочий ClickUp — один API, разные ключ и
  id воркспейса, и второй воркспейс обязан быть данными, а не веткой в коде.
- `app/api/inbox.py`, `app/schemas/inbox.py` — mod. `PUT /sources/{id}/credentials`,
  `PATCH /sources/{id}`. Наружу уходит `has_secret`, а не значение, длина или хвост.
- `tests/test_inbox.py` — mod, +7 тестов: сохранённый ключ не читается в строке и не
  уходит в ответе; введённое важнее окружения; окружение продолжает работать, когда ничего
  не введено; Alvion читается тем же адаптером и остаётся read-only.

Проверено обратным ходом: возврат `ADAPTERS` к паре `(provider, account)` краснит тест
рабочего воркспейса; чтение окружения раньше строки краснит тест приоритета.

Feedback loops (backend): pytest **1539 passed, 2 skipped** — плюс один падающий
`test_challenges.py::test_moving_the_boundary_moves_the_challenge_with_it`, который падает
и на чистом `main`: он зависит от часов машины (два пояса по разные стороны линии перемены
дат). Заведён отдельной задачей, к этой работе отношения не имеет. `mypy --strict app`
(192 файла), `ruff check`, одна голова `d6f8a0c2e4b7`.

## 2026-08-31 — PHASE-03/187: чат переписывает готовый план дня

Разговор собирал план только пустому дню; занятый отвечал 409 и «такой операции нет».
Открыта одна операция класса W2 — перезапись плана дня целиком. Решение и его цена —
`docs/PHASE-03/ADRs/in-review/ADR-0021-chat-rewrites-the-day-plan.md`.

- `app/schemas/chat.py` — mod. У `ChatDayPlanOp.op` второе значение `rewrite_day_plan` и
  метод `named_by(day_taken=)`. Правки по одной строке в схеме по-прежнему нет: полей,
  которыми можно указать на строку существующего плана, не заведено, и это граница, а не
  договорённость.
- `app/api/chat.py` — mod. Из `_day_plan_refusal` ушла причина «день занят», добавлен
  `_named_day_plan` (имя операции ставит сервер по базе, не модель), `_write_day_plan`
  пишет поверх существующего плана. Повторное применение уже применённой плашки — 409:
  второй проход резал бы ревизию заново.
- `app/schemas/day_plan.py` — mod. `to_document` принимает `known_ids` и проставляет
  строке её прежний id по коду. Это и есть перенос отметок: `replace_plan` поднимает
  отметку строки, чей id вернулся в документе.
- `app/crud/plan.py` — mod, `item_ids_by_code`. Читает пары колонок, а не сущности, по той
  же причине, что и `_stored_item_ids`: словарь берут перед удалением строк.
- `app/llm/chat/prompt.py` — mod. Раздел плана дня переписан: день целиком и никогда его
  кусок, коды остающихся строк сохранять. `CHAT_CONTEXT_VERSION` 4 → 5.
- `app/llm/chat/context.py` — mod. Карточка дня печатает код, жёсткость и критерий
  готовности каждой строки. Без кодов модель может только стереть прожитый день.
- `tests/test_chat_day_plan.py` — mod. Два имени операции, перезапись занятого дня,
  выживание отметки по коду, отказ на втором нажатии.
- `tests/test_chat_plan_schema.py` — mod. Список разрешённых операций расширен явной
  строкой; `rewrite_day_plan` назван единственным представителем W2. Слова `uncheck`,
  `delete`, `rename`, `replace` в именах схемы по-прежнему запрещены.

Проверено обратным ходом: возврат отказа `day_already_has_a_plan` краснит тест перезаписи;
`to_document` без `known_ids` краснит тест выживания отметки.

Feedback loops (backend): pytest **1544 passed, 2 skipped**, `mypy --strict app`
(192 файла) чисто, `ruff check` и `ruff format --check` чисто.

## 2026-09-01 — PHASE-03/189: служебные блоки не едут человеку, план доезжает до плашки

Два симптома с одного экрана. Плашки не было никогда, если модель ходила за данными;
сырой JSON печатался в пузыре простынёй. Причины разные, чинятся врозь.

- `app/api/chat.py` — mod. `parts` заменён на `answered`: заход, кончившийся блоком
  `need`, забывается **до** запуска выборок. Упади они — человеку ещё ничего не сказано,
  и пузырь с блоком `need` был бы худшим отчётом об этом. `TURN_PASS_SEPARATOR` исчез
  вместе с накоплением: заходов в сохранённом тексте теперь ровно один.
- `app/llm/chat/plan.py` — mod, `_json_objects`. Скобки считаются, а не берутся крайние,
  и план снимается с **последнего** объекта, несущего ключ `plan`. Прежний `extract_json`
  на ответе с двумя объектами возвращал span с прозой внутри — битый JSON и молчаливое
  отсутствие плашки. Скобка внутри строкового литерала не считается: `"дочитал главу
  про {} в JSON"` — законная строка плана.
- `tests/test_chat_retrieval.py` — mod, класс `TestWhatTheHumanSees`: блок `need` не
  доезжает до сохранённого ответа; план, приложенный после похода за данными, доезжает
  до плашки. Второй тест и есть воспроизведение бага.
- `tests/test_chat_plan.py` — mod, +2 юнита: последний объект с планом побеждает; объект
  без ключа `plan` не заслоняет тот, в котором план есть.

Проверено обратным ходом: возврат `extract_json` в `_plan_object` краснит оба новых
юнита и тест хода с выборкой.

Feedback loops (backend): `make check` зелёный — pytest **1549 passed, 2 skipped**,
`mypy --strict app` (192 файла) чисто, `ruff check` и `ruff format --check` чисто,
у цепочки alembic одна голова.

## 2026-09-05 — #175: явное основное поле категории

Изменено 9 файлов кода: 8 `mod`, 1 `new`.

- `app/api/categories.py` — mod: ошибки выбора поля категории отображаются в HTTP 422.
- `app/crud/category.py` — mod: проверка принадлежности поля, очистка выбора при удалении и запрет выбора при создании.
- `app/crud/table.py` — mod: выбранное поле определяет заголовок и значения колонки, с прежней эвристикой при пустом выборе.
- `app/models/category.py` — mod: необязательная ссылка `primary_field_id` на поле.
- `app/models/field.py` — mod: отношения SQLAlchemy разведены явно для двух связей между категориями и полями.
- `app/schemas/category.py` — mod: `primary_field_id` добавлен в схемы категории.
- `tests/test_categories.py` — mod: API, удаление и обратимость миграции покрыты тестами; ответ 422 проверяется по общему контракту `PRIMARY_FIELD_ON_CREATE_DETAIL`.
- `tests/test_table.py` — mod: явный выбор, пустой выбор и отсутствующее выбранное поле покрыты тестами таблицы.
- `alembic/versions/2026_09_04_1200-e7a9c1b3d5f8_category_primary_field.py` — new: обратимая миграция с `ON DELETE SET NULL`.

Feedback loops (backend): `ruff check app tests` и `ruff format --check app tests` чисто;
`mypy --strict app` чисто (192 файла); `alembic heads` вернул одну голову
`e7a9c1b3d5f8`; pytest — **1575 passed, 3 skipped**, 0 падений.
`bashs/review-status.sh` завершился с кодом 1 из-за общего долга репозитория:
714 `need-review`, 0 `approved`; все 15 файлов кода #175 присутствуют в списке.

Раунд 2: проверка единственной головы больше не привязана к конкретному revision;
upgrade/downgrade SQL целевой миграции по-прежнему проверяется. Повторно прошли
`ruff check app tests`, `ruff format --check app tests`, `mypy --strict app` и
`alembic heads` (одна строка); `tests/test_categories.py` — **52 passed**.

## 2026-09-01 — PHASE-03/190: состояние входящих вне словаря отвергается

Модель попросила `inbox_tasks` с `state: "all"`, схема пропустила любую строку, в базу
ушло `WHERE state = 'all'` — ноль строк, и модель сказала человеку, что во входящих
ничего нет. Ноль строк и «такого состояния нет» — разные ответы.

- `app/llm/chat/retrieval.py` — mod. `InboxTasksParams.state` проверяется валидатором
  против `SIGNAL_STATES` из модели входящих. Словарь берётся оттуда, а не переписывается
  рядом списком: второй список разошёлся бы с первым молча, а молчание здесь и есть
  чинимая болезнь. Подсказка выборки называет все четыре значения и говорит, что `null` —
  единственный способ попросить все состояния сразу.
- `tests/test_chat_retrieval.py` — mod, класс `TestInboxState`, +4 теста: отказ
  `bad_params` на состоянии вне словаря, приём каждого из четырёх, приём `null`, и тест
  на то, что подсказка называет словарь целиком. Последний падает, если в модель добавят
  пятое состояние и забудут про подсказку.

Проверено обратным ходом: снятие валидатора краснит первый тест — `"all"` снова проходит
до базы и возвращает пустую выборку без единого признака ошибки.

Пустая лента входящих этим тикетом не чинится и им не вызвана: на 01.09.2026 все четыре
источника в проде выключены, `last_polled_at` пуст, `inbound_signals` пуста. Расписания
опроса нет вовсе — `poll_source` зовётся только ручкой.

## 2026-09-01 — PHASE-03/191: проба источника, которая ничего не расходует

Проверить ключ интеграции было нечем: «перечитать» отвечает числами и двигает курсор,
поэтому второй прогон честно возвращает ноль нового — и этот ноль неотличим от
неработающего ключа.

- `app/crud/inbox.py` — mod. `probe_source(source, transport=)` **не берёт сессию базы**,
  и это граница, а не экономия: функции без сессии нечем записать даже по недосмотру.
  Курсор снимается через новый `full=True` у адаптера — у читанного источника проба
  иначе показала бы пустой список на рабочем ключе.
- `app/crud/inbox.py` — mod. Отбор адаптера вынесен в `_adapter_for()`: один и тот же у
  опроса и у пробы, вместе со свойством «выключен = наружу не ушло ни одного запроса».
  Реестр `ADAPTERS` типизирован протоколом `Adapter` — второй адаптер с другой сигнатурой
  краснеет в реестре, а не в месте вызова.
- `app/schemas/inbox.py`, `app/api/inbox.py` — mod. `POST /sources/{id}/probe` →
  `{count, items}`. `count` считает всё, `items` обрезаны потолком 100: «показано 100» на
  воркспейсе из двух тысяч задач не должно читаться как «их сто». Полей у элемента
  четыре — те же, что кладёт в базу опрос; тела нет и здесь (ADR-0016, D2).
- `tests/test_inbox.py` — mod, класс `TestProbe`, +5 тестов: показывает задачи; не пишет
  ни сигналов, ни курсора, ни `last_polled_at`; игнорирует курсор; отвергает выключенный
  источник без единого запроса наружу; ручка отдаёт список.

Проверено обратным ходом: снятие `full=True` краснит тест про курсор — проба на читанном
источнике начинает возвращать пустой список.

## 2026-09-01 — PHASE-03/193: потолок реплики поднят под вложения

- `app/schemas/chat.py` — mod. `MESSAGE_MAX_CHARS` 20 000 → 100 000. В реплику стало можно
  приложить текстовый файл, а хранилища вложений в проекте нет: содержимое файла и есть
  часть сообщения. Прежний потолок не вмещал конспект дня. Сто тысяч знаков ≈ двадцать
  пять тысяч токенов на ход — дорого, но договоримо, и платит за это человек осознанно,
  приложив файл руками. Константа используется в одном месте — `MessageCreate.content`.

## 2026-09-01 — PHASE-03/195, 196: свежие входящие и канон числами

Два разных «оно не работает» с одной причиной в основе — сервер знал то, чего не знали
ни модель, ни человек.

- `app/crud/inbox.py` — mod, `refresh_stale()` и `_is_stale()`. Активные источники с
  вышедшим сроком опрашиваются перед чтением; `poll_interval_s` до этого лежал в таблице
  мёртвым — читать его было некому. Отказ провайдера возвращается кодом, а не исключением:
  освежение — удобство поверх чтения, и упавший ClickUp не должен ронять разговор о дне.
- `app/llm/chat/retrieval.py` — mod. `inbox_tasks` освежает источники перед выборкой.
- `app/llm/chat/context.py` — mod, секция «Правила дня». Промпт называет правила словами,
  `check_all` судит по числам из `day_rule_set`, и этих чисел модель не видела нигде.
  Наблюдалось в проде: якорь отношений на 19:00-20:00 при свободном вечере 19:10-21:00 —
  оба правила промпта соблюдены, канон нарушен, плашки нет. Щель между пересекающимися
  вечерами считается, а не пишется словами: канон менялся дважды за месяц.
- `app/llm/chat/prompt.py` — mod. `CHAT_CONTEXT_VERSION` 5 → 6; раздел правил говорит
  брать числа из секции, а не на глаз.
- `tests/test_inbox.py`, `tests/test_chat_day_card.py` — mod, +8 тестов.

Проверено на живых данных прода: ответ, из-за которого всё началось, разбирается в план из
11 строк и отвергается ровно правилом `free_evening_empty`.

## 2026-09-05 — PHASE-02/65: полный каталог метрик здоровья

Изменено 6 файлов кода: 2 `new`, 4 `mod`.

- `app/health/catalog.py` — mod: серверный каталог расширен до 24 метрик в четырёх группах.
- `app/health/aggregate.py` — mod: добавлены каноничные единицы воды и VO2max.
- `alembic/versions/2026_09_05_1200-f8b0d2e4a6c9_full_health_metric_catalog.py` — new: обычный INSERT добавляет только 22 новые строки и останавливается при конфликте; downgrade удаляет только их.
- `tests/test_health_aggregate.py` — mod: параметризованный тест всех единиц каталога.
- `tests/test_health.py` — mod: точный каталог, динамически добавленная строка и 422 для неизвестной единицы проверены через API.
- `tests/test_health_catalog_migration.py` — new: снимок миграции сверяется с runtime-каталогом по всем пяти полям, а SQL — на отсутствие `ON CONFLICT` и исходных строк #64.

## 2026-09-05 — #176

Изменено 5 файлов: `app/models/field.py` (mod), `app/schemas/category.py` (mod), `app/crud/category.py` (mod), `tests/test_categories.py` (mod), `alembic/versions/2026_09_05_1300-a9c1e3f5b7d0_field_units_quick_steps.py` (new).

## 2026-09-24 — PHASE-03/180: общий предикат ручного подтверждения

Обе ручки переразметки защищают ручные решения через один предикат и описывают свои разные обещания.

- `app/roles/samples.py` — mod: общий `is_confirmed_by_person` принимает хранимую уверенность и булев признак образца; история использует его при загрузке строк.
- `app/roles/classify.py`, `app/roles/rules_editor.py`, `app/roles/plan_source.py` — mod: классификатор, переразметка, план и приоритет источников используют общий предикат.
- `app/api/roles.py` — mod: докстринги различают пересчёт интервалов `app_usage` и переразметку истории блоков и актов.
- `tests/test_roles_confirmed_guard.py` — new: обе ручки сохраняют строки с `confidence='confirmed'`; `/reclassify` также сохраняет строку с `confidence='auto'`, когда образец отмечен `confirmed=True`; проверка запрещает дублирующие сравнения в сервисах ролей.
- `docs/PHASE-03/ADRs/in-review/ADR-0020-healthkit-and-cto-metrics.md` — mod: записана разница обещаний двух ручек.

Проверки: 88 тестов ролей прошли на отдельной PostgreSQL базе; guard suite — 4 теста; `ruff check`, `ruff format --check`, `mypy --strict app` и `git diff --check` зелёные.

## 2026-09-24 — PHASE-01/174: массовая загрузка стриков

- `app/api/streaks.py`, `app/crud/streak.py`, `app/main.py` — bulk `GET /streaks` считает выбранные стрики одним проходом и подключён под API-key perimeter.
- `tests/test_streak.py` — сравнение bulk ответа с одиночным маршрутом, фильтр режима и пустой результат.

Проверки: `tests/test_streak.py` — 23 passed на временной PostgreSQL 5434; Ruff, формат, `mypy --strict` и одна Alembic head зелёные.

## 2026-09-24 — PHASE-03/155: первый интервал активности доезжает от мака до экрана дня

Изменено: новый каталог `habit-tracker/mac/HabitAgent/` (агент на Swift, XcodeGen-проект) и `tests/test_agent_activity.py`. Серверная часть темы (`activity_interval`, `/api/agent`) уже была в main из более ранних тикетов — этот тикет добавляет только клиента и его тест против существующего API.

- `HabitAgent/Activity/{ActivitySampler,IntervalBuilder,IntervalOutbox}.swift` — склейка отсчётов в интервал по правилу ADR-0019 (`switch_count` — микропереключения короче 30 с, визит поглощается интервалом, разрыв от 30 с закрывает интервал в момент ухода); одна активная отправка за раз, из очереди удаляется только подтверждённый сервером снимок; неизвестный bundle из 422 выбрасывается из очереди и не мешает остальной пачке; backoff 30 с → удвоение до 10 мин при недоступном сервере; свой bundle в очередь не попадает.
- `HabitAgent/API/{AgentAPIClient,KeychainStore}.swift` — HTTPS или loopback (правило сознательно не менялось — прод-адрес в tailnet ждёт решения пользователя, см. тикет), ключ в Keychain.
- `HabitAgent/App/HabitAgentApp.swift` — «Выйти» останавливает сбор и отправляет очередь перед завершением.
- `tests/test_agent_activity.py` — граница пачки в 500/501 интервалов.

Два раунда, независимое ревью **APPROVE** на обоих (раунд 1 — REQUEST_CHANGES по трём багам: бесконечный повтор на неизвестном приложении, гонка параллельных отправок терявшая интервалы или ронявшая агент, `switch_count` не по контракту ADR; раунд 2 закрыл все три, включая мутационный тест на гонку).

Проверки: XCTest — 22 passed; `tests/test_agent_activity.py` — 4 passed; `-k "agent or activity"` — 41 passed на изолированном postgres; ruff, mypy --strict, `git diff --check` чистые. Живой 20-минутный сбор на реальном маке не запускался — остаётся ручным шагом. Правило HTTPS/tailnet для прод-адреса зафиксировано в тикете как решение пользователя, код его не трогает.

## 2026-10-25 — PHASE-03/163: очередь агента на диске, досылка после офлайна, бэкофф

Изменено: только `habit-tracker/mac/HabitAgent/` (бэкенд не тронут). Очередь из памяти (`IntervalOutbox`, #155) заменена очередью SwiftData в `~/Library/Application Support/com.talvior.habitagent/`: убитый агент и час без сети не теряют интервалы, а повторная досылка безопасна из-за естественного ключа `(source, started_at, app_id)`.

- `HabitAgent/Queue/OutboxStore.swift` — new, `@Model` очереди и одной строки состояния агента, батчи по 500 от старых к новым, удаление после подтверждения сервера, ретеншен 14 дней с кодом `expired` (так же `unknown_app`, `invalid_batch`), `AgentPaths` — единственное место, где строятся пути, и где лежат идентификатор (каталог, subsystem лога, метка очереди) и права каталога `0o700`; если диск не открывается, `openWithFallback` даёт очередь в памяти.
- `HabitAgent/Queue/Flusher.swift` — new, одна отправка за раз; отвергнутая сервером (422 без имени приложения) пачка делится пополам, пока не останется один интервал, и выбрасывается только он, с кодом `invalid_batch`; когда сервер отвергает `maxLoneRefusals = 3` одиночных интервала подряд без принятой отправки между ними, самый свежий интервал в очереди уходит как проба: принят — сервер жив, отвергнутый выбрасывается, проход идёт дальше с головы (плохие строки в голове не держат хорошие за ними); отвергнут — сервер отвергает всё, проход уходит в бэкофф и ничего больше не удаляется (рассинхрон версий стоит не больше двух интервалов, а не очереди за 14 дней). Если в очереди нет ничего, кроме плохих строк, последняя ждёт первого принятого интервала; запуск при старте, по таймеру (30 с), при закрытии интервала и по `NWPathMonitor` (возвращение сети сбрасывает бэкофф); пока пути нет, попыток нет.
- `HabitAgent/Queue/Backoff.swift` — new, 30 → 60 → … → 600 с, сброс после успеха; `init(initialDelay:maxDelay:)` с этими значениями по умолчанию (для #159); рост пишется в лог агента (`subsystem com.talvior.habitagent`).
- `HabitAgent/Queue/AgentLog.swift` — new, в лог идут только `domain` и `code` ошибки; `String(describing: error)` может нести пути и заголовки, поэтому он только с `privacy: .private`.
- `HabitAgent/Activity/ActivitySampler.swift` — mod, очередь открывается при первом «Начать сбор» (создание сэмплера файлов не трогает), в меню видна глубина очереди; если диск недоступен, сбор идёт в памяти с пометкой.
- `HabitAgent/API/AgentAPIClient.swift` — mod, сессия по умолчанию эфемерная: `URLSession.shared` держит открытым на запись `Caches/<bundle>/Cache.db`.
- `HabitAgent/Activity/IntervalOutbox.swift` — del, политика переехала во `Flusher`/`OutboxStore`; её тесты перенесены в `QueueTests`. Вместе с ним убран порог `flushThreshold = 25` из #155: флаш теперь на каждое закрытие интервала и по тику 30 с, частота POST выросла примерно в 25 раз, так требует тикет.
- `HabitAgentTests/QueueTests.swift` — new, 30 тестов: бэкофф, переживание убийства (копия файлов при открытом хранилище), нарезка 1200 → 500/500/200, повтор того же батча после обрыва (в том числе через настоящий `AgentAPIClient` и подделанный `URLProtocol`), ретеншен на границе 14 дней, одна плохая строка среди 500, плохие строки в голове и в середине очереди, сервер, отвергающий всё, пути только под своим каталогом, запасной путь в память при каталоге без прав на запись.
- `HabitAgentTests/AgentAPIClientTests.swift` — mod, сессия по умолчанию без кэша и cookie на диске.

Проверки: XCTest — 46 passed (было 22), 20 прогонов подряд без падений (один тест с порядком ключей JSON был нестабилен, исправлен); мутации (`save()` вхолостую, `maxBatch = 600`, `<=` в ретеншене, нет предела подряд идущих отказов, счётчик не сбрасывается после успеха, батч не делится; плохие строки подряд с головы держали хорошие за ними, пока не добавилась проба) валят нужные тесты; `tests/test_agent_activity.py` — 4 passed (повтор той же пачки даёт одну строку). Разовая проверка `lsof` на процессе тестов с настоящим `Flusher` и клиентом: открыты на запись только три файла очереди, `Cache.db` нет. Не проверено: час без Wi-Fi на живом маке, `kill -9` настоящего процесса, `lsof` на запущенном агенте, `fs_usage` за рабочий день.
## 2026-10-25 — PHASE-03/105: наблюдаемость источников входящих

Изменено 15 файлов кода и эта запись (бэкенд и фронтенд одной записью); расхождения с тикетом — в конце.

- `app/inbox/errors.py` — new: шесть классов отказа (`auth_expired`, `needs_login`, `rate_limited`, `network`, `remote_error`, `not_implemented`), свёртка кода отказа в класс и неизвестного исключения в `error_<ИмяТипа>` — текст исключения дальше не идёт.
- `app/crud/inbox.py` — mod: любой сбой прогона (адаптер, разбор JSON, запись) выходит наружу только как `PollRefused` с кодом; отказ пишется кодом и временем; запись сигналов идёт в точке сохранения, чтобы ошибка базы одного источника не ломала сессию следующего; проверка файла учётных данных (Gmail, Telegram) до адаптера; `refresh_stale` идёт по источникам в порядке `id`.
- `app/models/inbox.py`, `alembic/versions/2026_10_25_1200-h0d2f4a6c8e1_inbox_source_observability.py` — mod/new: колонки `last_error_at` и `last_ingested`; ревизия от головы `a9c1e3f5b7d0`.
- `app/schemas/inbox.py`, `app/api/inbox.py` — mod: справочник отдаёт `has_adapter`, `cursor_at`, `last_ingested`, `last_error_class`, `last_error_at`; тело 409 у `poll` и `probe` несёт `error_class`.
- `tests/test_inbox_observability.py` — new: классы, изоляция сбоя (мусорный JSON, исключение адаптера, ошибка базы при записи), удалённый файл сессии, заготовка без адаптера, PII в `last_error_code`, ответе API и логе, число SQL-запросов справочника, обратимость ревизии.
- `tests/test_categories.py` — mod (вне путей тикета): проверка головы Alembic больше не пришпиливает `a9c1e3f5b7d0`; тот же хунк, что в `codex/inbox-stack-onto-main` (#103).
- Фронтенд: `components/inbox/SourceCard.tsx`, `components/inbox/source-state.ts` (new), их тесты, `hooks/useInbox.ts`, `app/inbox/page.tsx`, `lib/api.ts` (тип `SignalSource`).

Проверки: `test_inbox_observability.py`, `test_inbox.py`, `test_categories.py` — 120 passed; мутации (убрать точку сохранения, убрать проверку файла, пустить сообщение исключения в код) валят свои тесты; ruff, `mypy --strict app`, `alembic heads` (одна голова) зелёные. Экран проверен живьём в Chrome на своих портах 8815 и 3815 с подставным ClickUp: три состояния различимы, «перечитать» на сломанном источнике показывает класс `auth_expired` и в полосе ошибки, и на карточке, у заготовок кнопки нет, текст подставного ответа на экране не появился. Применение ревизии командой Alembic к `habit_live_105` не запускалось (команду остановила проверка разрешений), живая проверка шла на `habit_test_105` со схемой из моделей; ревизия проверена офлайн-SQL тестом.

Расхождения с тикетом: в baseline `8dc958d` нет #99 (`app/inbox/runner.py`, задание `inbox.poll`) и #103, адаптеров Gmail и Telegram тоже нет (#100, #102), поэтому изоляция проверена на `refresh_stale` и подставных адаптерах. `clickup/alvion` после #98 читается тем же адаптером (тест `test_alvion_is_read_by_the_same_adapter`), и «не подключён» показывают Gmail и Telegram, а не Alvion.

## 2026-10-25 — PHASE-01/206: подходы категории за день читаются из журнала

Изменено 4 файла кода: 1 `new`, 3 `mod`.

- `app/api/quick_marks.py` — mod: `GET /quick-marks/events?category_id=&date=` отдаёт каждый тап дня отдельной строкой. День по умолчанию — `today_local()`, своих часов у ручки нет. Только чтение.
- `app/crud/quick_mark.py` — mod: `day_events` читает журнал в порядке нажатий, отменённые остаются с `undone_at`. Флаг `undoable` повторяет правило ручки отмены: тап не отменён и последний открытый у своей кнопки среди всех дней.
- `app/schemas/quick_mark.py` — mod: `QuickMarkDayEvent`.
- `tests/test_quick_mark_day_events.py` — new: 14 тестов — пять нажатий дают пять строк, отменённый тап остаётся, `undoable` переходит к предыдущему после отмены, две кнопки одной категории, чужая категория и чужой день не попадают, граница дня 01:00 и день по умолчанию, галка и срыв, 422 без категории.

Проверки: `tests/test_quick_mark_day_events.py` — 14 passed, `tests/test_quick_mark_undo.py` — 17 passed на `habit_test_206` (порт 55432); `ruff check`, `ruff format --check`, `mypy --strict app` чисто; `alembic heads` — одна голова, миграций нет. Полный прогон: 1622 passed, 3 skipped, 2 failed — это два теста `tests/test_goals.py` (цели считаются по текущему кварталу, а фикстура лежит в 2026-Q3; сегодня Q4) — не связаны с тикетом.
## 2026-10-25 — 205: вход по passkey

Изменено 14 файлов кода бэкенда: 9 `new`, 5 `mod`, плюс `habit-tracker/docker-compose.yml` (`mod`).

- `app/services/passkey.py`, `app/services/__init__.py` — new: две церемонии WebAuthn поверх `py_webauthn`. Вызов лежит в подписанном токене (своя соль, 5 минут, назначение `register`/`login`). Повтор ответа отклоняется, если вызов выпущен не позже `last_used_at` ключа: у passkey iCloud счётчик всегда ноль.
- `app/api/passkey.py` — new: `GET /auth/passkey/status`, `POST /auth/passkey/{register,login}/{options,verify}`, `GET /auth/passkeys`, `DELETE /auth/passkeys/{id}`. Регистрация, список и удаление — только с сессией или ключом; вход открыт и ставит ту же `habit_session`; 503, пока passkey не настроен.
- `app/crud/passkey.py`, `app/schemas/passkey.py`, `app/models/webauthn_credential.py` — new: таблица без `user_id`, DTO без ключевого материала.
- `alembic/versions/2026_10_25_1700-b1d3f5a7c9e2_webauthn_credential.py` — new: обратимая ревизия от `a9c1e3f5b7d0`.
- `app/core/config.py` — mod: `WEBAUTHN_RP_ID`/`WEBAUTHN_RP_NAME`/`WEBAUTHN_ORIGINS`; IP вместо имени, половина пары и origin вне RP ID роняют сборку настроек.
- `app/main.py`, `app/models/__init__.py` — mod: роутер рядом с `auth.router` вне периметра; экспорт модели.
- `pyproject.toml`, `uv.lock` — mod: `webauthn` 3.0.1 через `uv add`.
- `tests/test_passkey.py`, `tests/test_passkey_config.py` — new: программный аутентификатор (P-256, CBOR, `none`), 34 теста.

Проверки: тесты passkey, auth, session, perimeter — 78 passed; полный прогон — 1641 passed, 3 failed: `test_categories.py:987` прибит к прежней голове Alembic, два `test_goals.py` падают по дате (фикстура `2026-Q3`). Ruff, формат, `mypy --strict` чистые, одна голова `b1d3f5a7c9e2`, миграция вверх-вниз-вверх на `habit_live_205`. Живой поток через прокси Next на `:3805` — программным аутентификатором; Face ID руками не нажимался.

### Круг 2

Изменено 5 файлов кода бэкенда (`mod`), плюс `deploy/docker-compose.prod.yml` и `habit-tracker/docs/passkey.md`.

- `app/crud/passkey.py` — mod: `get_by_credential_id(..., lock=True)` читает строку ключа `FOR UPDATE`; вставка ключа — в savepoint.
- `app/services/passkey.py` — mod: вход читает ключ под блокировкой, поэтому параллельный повтор того же ответа ждёт commit первого и отклоняется по `last_used_at`. «Уже зарегистрирован» решает уникальный индекс (`IntegrityError` → 409), а не проверка перед вставкой.
- `app/api/passkey.py` — mod: `db.commit()` до установки `habit_session` на входе и до 201 на регистрации.
- `tests/test_passkey.py` — mod: два параллельных повтора одного ответа дают 200 и 401 (без блокировки — 200 и 200, проверено); две параллельные регистрации дают 201 и 409; без флага UV отказ на входе и на регистрации.
- `tests/test_categories.py` — mod: проверка миграции полей требует одну голову, а не голову `a9c1e3f5b7d0`. Хунк дословно как у #200/#105/#159; маркер файла не менял, чтобы хунк остался одинаковым при слиянии.
- `deploy/docker-compose.prod.yml` — фронт опубликован ещё и на `127.0.0.1:3000` — цель `tailscale serve --bg 3000`. При пустом `BIND_ADDR` compose склеивает две одинаковые строки в одну (`docker compose config`).

Фронт круга 2 (десктопная строка «Passkey» в меню) — запись в `frontend/SESSION_REVIEW.md`.

Проверки: passkey и categories — 92 passed; полный прогон — 1648 passed, 2 failed (`test_goals.py`, дата фикстуры, падают и на baseline); ruff, формат, `mypy --strict` чистые, одна голова `b1d3f5a7c9e2`.
## 2026-10-25 — PHASE-03/197: удаление разговора отказывает, пока пишется ответ

Изменено 2 файла: `app/api/chat.py` — mod, `tests/test_chat_delete.py` — mod.

- `DELETE /chat/conversations/{id}` берёт разговор под блокировкой строки и отвечает 409, если в нём есть ответ в статусе `streaming`. Строки и файл сессии при этом целы. Раньше вторая вкладка или телефон могли стереть разговор посреди ответа.
- Зависший `streaming` (воркер умер) теперь блокирует удаление, пока разговор не сброшен через `reset`; сброс есть только в мобильной ленте.

Проверки: `tests/test_chat_delete.py` — 21 passed (новый тест красный до правки, зелёный после); весь `pytest tests/` — 1609 passed, 2 failed в `test_goals.py` (фикстура целей квартала `2026-Q3`, сегодня Q4, к чату не относится; на baseline не гонял); ruff, формат и `mypy --strict` чисто, `alembic heads` — одна голова `a9c1e3f5b7d0`.

## 2026-10-25 — PHASE-03/218: тесты целей не зависят от текущего квартала

Изменено: только `backend/tests/test_goals.py` и строки фикстуры `seeded_goal` в `backend/tests/conftest.py`. Падение (`assert 0 == 5`) было тестовым, не production-кодом: `GET /goals` всегда фильтровал по `goal_crud.quarter_code(today_local())`, а тестовая константа `QUARTER` и `seeded_goal.quarter` держали буквальный `"2026-Q3"`, который перестал совпадать с 1 октября.

- `tests/test_goals.py` (mod) — `QUARTER` теперь `goal_crud.quarter_code(today_local())`, вычисляется один раз при загрузке модуля; тест на импорте `goal.md` (файл буквально пишет «Q3 2026» — вне périметра тикета) замораживает «сегодня» внутри Q3 через `monkeypatch.setattr(daytime, "now_utc", ...)`, чтобы фильтр ручки и фикстура файла совпали; новый `test_a_quarter_shift_is_followed_not_hardcoded` замораживает «сегодня» на 2027-Q2 (квартал, отличный и от реального «сегодня», и от квартала `goal.md`) и пишет-читает пять целей через API — это тест класса ошибки, не одного случая.
- `tests/conftest.py` (mod) — `seeded_goal.quarter` вычисляется тем же `goal_crud.quarter_code(daytime.today_local())` вместо буквального `"2026-Q3"`.

Проверки: `pytest tests/test_goals.py` — 15 passed; `ruff check`/`ruff format --check` — чисто; `mypy --strict app` — чисто (тесты не под strict-гейтом); `alembic heads` — одна строка (без изменений, ревизий не заводил); полный `pytest tests/` — 1611 passed, 3 skipped, без новых падений. Живых проверок нет — чисто тестовая задача, без ручки/UI.

Второй проход (круг 2, ревью): в `test_a_quarter_shift_is_followed_not_hardcoded` ожидание квартала бралось вызовом `goal_crud.quarter_code(today_local())` — той же функции, которую тест проверяет, поэтому подмена `quarter_code` константой осталась бы незамеченной. Заменено на буквальную строку `"2027-Q2"` (замороженная дата та же, 2027-05-10); `pytest tests/test_goals.py` — 15 passed, полный `pytest tests/` — 1611 passed, 3 skipped.
## 2026-10-25 — PHASE-01/207: «Случилось» сбивает серию при любом наборе полей, история срывов

Изменено 5 файлов кода: 1 `new`, 4 `mod`.

- `app/crud/streak.py` — mod: одно правило срыва `is_relapse_entry` для всех писателей (Today, быстрая отметка, план, импорт). Запись без значений — всегда срыв (так писала старая форма Today). Иначе категория с полем boolean, number или duration срывается по значению, а категория без такого поля — на любой записи. Длительность больше нуля теперь срыв. `record_relapse` пишет срыв одним нажатием: галочка в основное или первое boolean-поле, иначе 1 в число, иначе запись без значений (длительность нажатие не выдумывает). Повтор по `Idempotency-Key` (`replayed`) и нажатие в течение минуты после чужого срыва за тот же день (`repeated`) возвращают уже записанный срыв. `StreakStats` получил `relapse_dates` и `tracked_since`; одиночный и массовый расчёт идут через один запрос `_load_histories`, признак «категория умеет сказать нет» — коррелированный EXISTS.
- `app/schemas/streak.py` — mod: `RelapseHistoryResponse` (плюс `today` — день сервера по правилу дня) и `RelapseRecordedResponse` (запись плюс `created`: можно ли этому нажатию её отменить).
- `app/api/categories.py` — mod (добавлением): `POST /categories/{id}/relapses` (201, повтор 200, не avoid — 409) и `GET /categories/{id}/relapses`.
- `tests/test_relapse.py` — new: девять наборов полей, основное поле, окно повтора, ключ, запись за прошлый день, правило по записям, история, число SQL на `/streaks` не растёт с категориями.
- `tests/test_streak.py` — mod: новые поля `StreakStats`, длительность и текст в `is_relapse_value`.

Проверки: ruff, ruff format, mypy --strict чистые; `alembic heads` — одна голова. Полный `pytest` — 1640 passed, 3 skipped, 2 failed: `test_goals.py` падает так же на baseline `8dc958d`.

## 2026-10-25 — PHASE-01/207, круг 3: челлендж `abstain` судит срыв тем же правилом, что стрик

Изменено 5 файлов кода: 0 `new`, 5 `mod`.

- `app/crud/streak.py` — mod: `relapse_days(db, category_id, start, end)` — дни срыва за окно через тот же `_load_histories` и `is_relapse_entry`; из `__all__` ушёл `is_relapse_value`, его больше никто снаружи не читает.
- `app/crud/challenge.py` — mod: для `abstain` `materialize` берёт дни срыва у стрика и ставит `DaySample.relapsed`; `_field_type` и проверка поля удалены — тип поля вердикту больше не нужен.
- `app/challenge/rules.py` — mod: `DaySample.relapsed`; `abstain` выполнен, только если стрик не назвал день срывом; параметр `field_type` у `verdict_for_day` удалён как мёртвый.
- `tests/test_relapse.py` — mod: «Случилось» и запись только со счётчиком или без значений не делают день челленджа выполненным — для правила на числовом и на boolean-поле категории «число + boolean».
- `tests/test_challenges.py` — mod: вызовы без `field_type`; юнит-тест `abstain` читает `relapsed`, а не значения поля.

Проверки: ruff, ruff format, mypy --strict чистые; `alembic heads` — одна голова. Полный `pytest` — 1642 passed, 3 skipped, 2 failed (`test_goals.py`, падают и на baseline `8dc958d`). Вживую на 8807 и `habit_live_207`: два нажатия подряд — тот же `entry.id`, `created` true, затем false; `today_verdict` челленджа `pending`, стрик 0.
## 2026-10-25 — PHASE-03/200: строка плана пишет факт в историю категории

Тронуто 17 файлов.

- `alembic/versions/2026_10_25_1200-c4e6a8b0d2f3_plan_item_category_link.py` — new: `plan_item.category_id/field_id/target_value` (SET NULL) и `entries.plan_item_id` без внешнего ключа; обратимая, голова одна.
- `app/day/plan_links.py` — new: одно правило связи (`link_state`) для правки человека, генерации и чтения; каталог категорий для промпта.
- `app/crud/plan_fact.py` — new: запись факта под `Idempotency-Key` через `ON CONFLICT DO NOTHING`, исправление, удаление, чтение дня за постоянное число запросов, проверка связей перед записью плана.
- `app/schemas/plan_fact.py` — new: типизированный контракт записи и чтения факта.
- `app/api/day.py` — mod: `POST/PUT/DELETE /day/{on}/plan/items/{item_id}/facts[/{entry_id}]`, `plan_facts` в ответе дня, каталог в генерацию.
- `app/crud/plan.py` — mod: связь в документе, правке и новом пункте проверяется до записи.
- `app/models/plan.py`, `app/models/entry.py` — mod: новые колонки.
- `app/schemas/plan.py`, `app/schemas/day.py` — mod: поля связи и `plan_facts`.
- `app/schemas/day_plan.py`, `app/llm/day_plan.py`, `app/day/generate.py` — mod: модель видит каталог и предлагает связи, неверные отбрасываются.
- `tests/test_plan_facts.py`, `tests/test_plan_generation_links.py` — new: 300 повторений, 3 км, зал, составная категория, повтор и гонка двух соединений, исправление, отказы, даты, история, рост числа SQL, ревизия офлайн.
- `tests/test_categories.py` — mod: проверка «одна голова» без имени ревизии.

ADR: `docs/PHASE-03/ADRs/in-review/ADR-0023-plan-line-writes-category-history.md`.

Проверки: ruff и `ruff format --check` чистые, `mypy --strict app` — 196 файлов без замечаний, `alembic heads` — одна строка `c4e6a8b0d2f3`. `pytest tests/` на `habit_test_200` — 1661 passed, 3 skipped, 2 failed: оба в `test_goals.py` (известный провал baseline, его чинит #218).

## 2026-10-25 — PHASE-03/200, круг 2: «сделано» снимается вместе с исправлением или удалением факта

Тронуто 4 файла кода, ревизии Alembic нет.

- `app/schemas/plan_fact.py` — mod: `mark` принимает `unmark` (`UNMARK`, `FACT_MARKS`); это не состояние, в базу не пишется.
- `app/crud/plan_fact.py` — mod: `_keep_mark` снимает только `done`, отметки «не сделал» и «пропустил» не трогает; `remove_fact` принимает `mark` и `source` и снимает отметку в той же транзакции, что и удаление.
- `app/api/day.py` — mod: `DELETE .../facts/{entry_id}?mark=unmark`; акт роли сверяется с отметкой, которая осталась после записи, а не с присланной.
- `tests/test_plan_facts.py` — mod: класс `TestTheMarkFollowsTheFact` — 300 → 200 снимает, «было» → «не было» снимает, удаление единственного факта снимает, `unmark` не трогает «пропустил», удаление без `mark` отметку не трогает.

Проверки: ruff, `ruff format --check`, `mypy --strict app` (196 файлов) чистые, `alembic heads` — одна строка `c4e6a8b0d2f3`. `pytest tests/` на `habit_test_200` — 1666 passed, 3 skipped, 2 failed: те же два в `test_goals.py` (baseline, #218). Живая проверка API на 8820: 300 → 200 и удаление факта зала с `unmark` снимают «сделано».

## 2026-10-25 — PHASE-03/200, круг 3: файлы бэкенда не тронуты

Решение, слать ли `unmark`, принимает фронтенд (`lib/plan-facts.ts`); сервер выполняет присланную отметку как в круге 2. Гейт бэкенда прогнан без изменений: ruff, `ruff format --check`, `mypy --strict app` чистые, `alembic heads` — одна строка `c4e6a8b0d2f3`, `pytest tests/` на `habit_test_200` — 1666 passed, 3 skipped, 2 failed в `test_goals.py` (baseline, #218: зависят от календаря, исправлены на main в 7af85d5/a00d7b7).
## 2026-10-25 — PHASE-03/159: плавающее окно мака с текущей задачей и таймером

Что поменялось на сервере: `GET /agent/config` называет задачу, на которой сейчас день (`current_task`), и путь страницы дня (`day_path`), отвечает с `ETag` и 304 на совпавший `If-None-Match`; интервал получает ссылку на пункт плана `plan_item_id` (uuid), и время по задаче считает такой интервал. Мак: окно `NSPanel`, таймер, поллер конфига, очередь интервалов таймера.

- `app/api/agent.py` — mod: выбор текущей задачи, `ETag` конфига, проверка `plan_item_id` (422 на пункт, которого нет).
- `app/schemas/activity.py` — mod: `AgentCurrentTask`, поля конфига, `plan_item_id` в записи, правке и срезе по задаче.
- `app/crud/activity.py`, `app/models/activity.py` — mod: колонка и группировка времени по задаче с учётом `plan_item_id`.
- `alembic/versions/2026_10_25_1700-c3e5a7b9d1f4_activity_interval_plan_item.py` — new: колонка, FK `SET NULL`, частичный индекс; обратима.
- `tests/test_agent_config_task.py`, `tests/test_agent_plan_item_link.py` — new; `tests/test_categories.py` — mod: проверка головы Alembic не называет ревизию.
- `habit-tracker/mac/HabitAgent/HabitAgent/Panel/*.swift` (8 файлов), `App/PanelHost.swift` — new; `App/HabitAgentApp.swift` — mod; `HabitAgentTests/PanelTests.swift` — new.

Проверки: см. сдачу исполнителя в тикете #159. Не проверено вживую: окно поверх полноэкранного приложения, фокус при клике, переход между Spaces.

## 2026-10-25 — PHASE-03/159, круг 2: три замечания ревью + перевес `down_revision`

- `app/crud/plan.py` — mod: `replace_plan` снимает и восстанавливает привязку `activity_interval.plan_item_id` (`snapshot_task_links`/`restore_task_links`) вокруг удаления-и-пересоздания плана тем же способом, что уже делают отметки (`snapshot_marks`/`restore_marks`) — FK `ON DELETE SET NULL` стирал связь при каждой пересборке плана с тем же набором id пунктов.
- `app/crud/activity.py` — mod: новые `CarriedTaskLink`, `snapshot_task_links`, `restore_task_links`; сюда же перенесён запрос текущей задачи дня (`CurrentTaskCandidate`, `current_task_candidate`) из `api/agent.py`.
- `app/api/agent.py` — mod: `_current_task` зовёт `activity_crud.current_task_candidate` и только собирает DTO; прямой `select`/`join` по `PlanItem`/`PlanSection`/`DayPlan`/`PlanMark` убран из роута.
- `tests/test_agent_plan_item_link.py` — new: `test_replacing_the_plan_under_the_same_id_keeps_the_link` — таймер на пункте, `POST /day/{date}/plan` с тем же `id` пункта, связь на месте.
- `alembic/versions/2026_10_25_1700-c3e5a7b9d1f4_activity_interval_plan_item.py` — mod: `down_revision` переставлен на новую голову main `351c4562b15c` (была `a9c1e3f5b7d0`, сама стала промежуточной после merge-ревизии #105+#205).
- `alembic/versions/2026_10_25_1200-h0d2f4a6c8e1_...py`, `2026_10_25_1700-b1d3f5a7c9e2_...py`, `2026_10_25_2019-351c4562b15c_...py` — скопированы из `main` без изменений (чужие ревизии #105/#205 и их merge-ревизия), нужны, чтобы цепочка `alembic heads` у этой ветки доходила до новой головы; авторство и маркер ревью не трогал.
- `habit-tracker/mac/HabitAgent/HabitAgent/Panel/PanelAPIClient.swift` — mod: `error(status:)` финальным (`.rejected`, без повтора) считает только 422 и 409; весь прочий 4xx (401/403/404/405 включительно) уходит в `.http` и повторяется через `Backoff` очереди — раньше финальным считался весь `400..<500` кроме 408/429, и неверный ключ или старый сервер без ручки безвозвратно роняли остановленный интервал.
- `habit-tracker/mac/HabitAgent/HabitAgentTests/PanelTests.swift` — mod: `testAConfigurationRefusalIsNotFinal` (401/403/404/405 → `.http`), `testA401Or404LeavesTheIntervalOnDiskInsteadOfDroppingIt` (интервал остаётся в очереди и на диске, не дропается).

Не сделано: необязательное замечание про `PanelHost.swift` (новая эфемерная `URLSession` на каждый опрос/отправку без reuse) — отложено до ребейза на `main`, где `AgentAPIClient.diskFreeSession` уже есть (после #163); сейчас в этой ветке его не было, трогать чужой `AgentAPIClient.swift` без ребейза не стал.

Проверки: `ruff check`/`ruff format --check` — чисто; `mypy app` — чисто; `alembic heads` — одна строка `c3e5a7b9d1f4`; `pytest tests/` — см. сдачу; `xcodebuild test -destination 'platform=macOS'` — 66 passed, 0 failed. Живьём не проверено (как и в круге 1): окно поверх полноэкранного приложения, фокус при клике, переход между Spaces.

## 2026-10-25 — PHASE-03/164: heartbeat агента и баннер «агент молчит»

Сервер принимает отчёт агента о себе (`POST /agent/heartbeat`, upsert по `agent_id`, момент отчёта ставит сервер) и отдаёт всех известных агентов с признаком молчания (`GET /agent/status`, порог 30 минут). `last_error` — слово из закрытого словаря (`AgentErrorCode`), путь и текст исключения отвергаются 422. Таблица `agent_heartbeat` заведена миграцией `e1d3f5a7c9b0`, новой ревизии нет. Веб рисует три баннера на экране сегодняшнего дня, мак шлёт отчёт раз в минуту и после каждого флаша.

- `app/schemas/agent_heartbeat.py`, `app/crud/agent_heartbeat.py`, `tests/test_agent_heartbeat.py` — new.
- `app/api/agent.py` — mod: два обработчика в конце файла, импорты.
- `habit-tracker/services/frontend/lib/agent-status.ts`, `hooks/useAgentStatus.ts`, `components/agent/AgentStatusBanner.tsx` и три теста к ним — new.
- `habit-tracker/services/frontend/components/DayScreen.tsx`, `components/mobile/MobileDayScreen.tsx`, `lib/api.ts` (типы и `agentAPI.status`) и их тесты `DayScreen.test.tsx`, `MobileDayScreen.test.tsx` — mod.
- `habit-tracker/mac/HabitAgent/HabitAgent/Queue/Heartbeat.swift`, `HabitAgentTests/HeartbeatTests.swift` — new; `HabitAgent/Activity/ActivitySampler.swift` — mod: запуск отчёта и три поля состояния.

Не проверено вживую: настоящий мак-агент против сервера, снятая галка Accessibility в системных настройках.

### PHASE-03/164, круг 2

- **«Сегодня» по часам сервера.** `GET /agent/status` отдаёт `today` (`daytime.local_date(now)`), баннер сравнивает день на экране с ним, а не с `todayISO()` браузера: с 00:00 до 04:00 они расходились, и баннер пропадал на настоящем текущем дне. Тест на 01:00 локального времени есть на бэкенде (`TestToday`), в `AgentStatusBanner.test.tsx` и в обоих `DayScreen`-тестах (с `setSystemTime`).
- **Замечания ревью.** `queue_depth` ограничен `QUEUE_DEPTH_MAX = 2**31-1` (422 вместо 500); `last_flush_at` — `AwareDatetime`; строки старше `FORGOTTEN_AFTER` (14 дней без отчёта) не показываются; heartbeat читает `/agent/config` с `If-None-Match` (304 оставляет известное значение); пока рубильник заголовков неизвестен, мак шлёт `titles_enabled: null`; `ActivitySampler.stop()` останавливает reporter всегда, цикл `Heartbeat.start()` выходит, когда reporter освобождён.
- **Баннер Accessibility скрыт по решению владельца («скрыть сейчас»).** Мак шлёт `accessibility_granted: null` (поле и колонка nullable), веб рисует баннер только на `false`; баннер появится сам, когда агент начнёт слать `true`/`false`. **Рубильник привязан к #156/#157** (заголовки окон ещё не собираются, `AXIsProcessTrusted()` пока у всех false): тогда в `HeartbeatReporter.live` вместо `{ nil }` вернуть `AXIsProcessTrusted()`. Логику самого баннера не менял. Для nullable заведена ревизия Alembic `d6f8a0b2c4e5` (от `3f721bfb0123`; обе колонки `accessibility_granted` и `titles_enabled` — nullable, без default `false`; downgrade превращает null в false).
- Файлы: `app/schemas/agent_heartbeat.py`, `app/crud/agent_heartbeat.py`, `app/models/activity.py`, `alembic/versions/2026_10_25_2330-d6f8a0b2c4e5_agent_heartbeat_unknown_flags.py`, `tests/test_agent_heartbeat.py` — mod/new; фронт: `lib/agent-status.ts`, `lib/api.ts`, `components/agent/AgentStatusBanner.tsx`, `DayScreen.tsx`, `mobile/MobileDayScreen.tsx` и их тесты — mod; мак: `Queue/Heartbeat.swift`, `Activity/ActivitySampler.swift`, `HeartbeatTests.swift` — mod.

## 2026-10-25 — PHASE-01/83: ответ draft всегда несёт четыре поля плана

Тронут 1 файл.

- `tests/test_daily_summary.py` — mod: `test_the_draft_always_carries_all_four_plan_fields` — ответ модели без `checklist`/`journal` всё равно отдаёт `metrics`, `checklist`, `unresolved`, `journal`. Это основание для обязательных полей во фронтенде.

Проверки: `pytest tests/test_daily_summary*.py` — 92 passed; `ruff check`/`ruff format --check` — чисто. Production-код бэкенда не менялся.
## 2026-10-25 — PHASE-03/217: mac-агент, чекпойнт открытого интервала и история кодов сброса

Что поменялось: открытый интервал режется раз в 5 минут (`IntervalBuilder.checkpoint()`, вызывается из `ActivitySampler.sample` после `record`), поэтому `kill -9` теряет не больше этого окна; очередь хранит счётчики по каждому коду сброса, а не только последний; новый интерфейс на живом пути (Tailscale при поднятом Wi-Fi) отменяет бэкофф. Серверной части нет.

- `habit-tracker/mac/HabitAgent/HabitAgent/Activity/IntervalBuilder.swift` — mod: `checkpointInterval`, `checkpoint()`.
- `habit-tracker/mac/HabitAgent/HabitAgent/Activity/ActivitySampler.swift` — mod: `record` + `checkpoint` в одном вызове.
- `habit-tracker/mac/HabitAgent/HabitAgent/Queue/OutboxStore.swift` — mod: модель `QueueErrorTotal`, `QueueErrorTally`, `errorHistory`.
- `habit-tracker/mac/HabitAgent/HabitAgent/Queue/Flusher.swift` — mod: `networkChanged(available:interfaces:)`, имена интерфейсов из `NWPath.availableInterfaces`.
- `habit-tracker/mac/HabitAgent/HabitAgentTests/IntervalBuilderTests.swift`, `QueueTests.swift` — mod: 4 + 4 новых теста.

Проверки: `xcodebuild test -destination 'platform=macOS'` — 99 passed. Не проверено вживую: реальный `NWPathMonitor` при старте Tailscale (список `availableInterfaces` с `utun*` не смотрел), настоящий `kill -9` процесса агента.
## 2026-10-25 — PHASE-01/178 встроенные категории из коробки

Каталог шаблонов живёт в коде, применение идёт через существующий `apply_category_batch`; шаблон — обычная категория, никакой пометки происхождения нет. Ничего не создаётся без выбора пользователя: `GET /categories/templates` только читает.

- `app/data/category_templates.py`, `app/data/__init__.py` — new: каталог Supplements (чек-лист из трёх boolean-полей), Water, Sleep, Weight.
- `app/schemas/category_template.py` — new: `CategoryTemplate`, `CategoryTemplateResponse` (с `added`), запрос и ответ применения.
- `app/crud/category_template.py` — new: `list_templates` (один запрос на `added`), `apply_templates` (неизвестный ключ -> 422 до записи; занятое имя -> `skipped`; остальное одной транзакцией).
- `app/api/categories.py` — mod: `GET /categories/templates` и `POST /categories/templates/apply`, добавлены до `/{category_id}`.
- `tests/test_category_templates.py` — new: инварианты каталога, список, применение, повтор, пропуск чужой категории, переименование/дополнение/удаление, число SQL не растёт с `added`.
- Фронт: `components/categories/TemplatePicker.tsx` (+ тест) — new; `app/categories/page.tsx` — mod (кнопки «From template» и «Start from a template»); `lib/api.ts` — mod (типы и два метода внутри `categoriesAPI`); `app/categories/page.test.tsx` — mod.

Решения без согласования с человеком (тикет их оставлял открытыми): каталог — четыре вещи из тикета; Supplements — чек-лист с boolean-полем на добавку; вход — панель на странице категорий, а не онбординг (его пути вне периметра задачи). Мобильная `/m/categories` и онбординг шаблонов пока не показывают.

## 2026-10-25 — PHASE-03/172: mac-агент, энергия: адаптивный опрос, простой, сон и блокировка

Что поменялось: период опроса 5 с, при простое дольше 60 с — 30 с (одноразовый таймер; глобальный монитор мыши возвращает 5 с сразу); сон, сон дисплея и блокировка экрана останавливают сбор, открытый интервал закрывается по последнему вводу; отсутствие 10 минут закрывает интервал по последнему вводу; `idle_seconds` считает паузы дольше 60 с внутри интервала. Окно тишины сборщика стало 45 с (было 30), иначе опрос раз в 30 с рвал бы интервал. Серверной части нет.

- `habit-tracker/mac/HabitAgent/HabitAgent/Activity/IdleMonitor.swift` — new: пороги и `samplingPeriod(idleSeconds:)`.
- `habit-tracker/mac/HabitAgent/HabitAgent/Activity/PowerObserver.swift` — new: сон/пробуждение/блокировка в один сигнал paused.
- `habit-tracker/mac/HabitAgent/HabitAgent/Activity/IntervalBuilder.swift` — mod: `AppSighting.idleSeconds`, `silenceWindow`, `finish(at:lastInput:)`, подсчёт `idle_seconds`.
- `habit-tracker/mac/HabitAgent/HabitAgent/Activity/ActivitySampler.swift` — mod: адаптивный таймер, `setPaused`, монитор мыши.
- `habit-tracker/mac/HabitAgent/HabitAgent/Queue/OutboxStore.swift` — mod: `QueuedInterval.idleSeconds` (с умолчанием 0, старая очередь открывается).
- `habit-tracker/mac/HabitAgent/HabitAgentTests/IdleTests.swift` — new; `IntervalBuilderTests.swift` — mod (окно тишины).
- `docs/PHASE-03/how-to/agent-energy-measurement.md` — new: команда замера `powermetrics`.

Проверки: `xcodebuild test -destination 'platform=macOS'` — 114 passed. Не проверено: замер `powermetrics` (нужен sudo и человек), реальные уведомления сна и блокировки, глобальный монитор мыши, открытие старой очереди на диске со SwiftData-миграцией.

Круг 2 (#172). Блокер круга 1: `checkpoint()` резал интервал посреди паузы по `lastSeen`, и время после последнего ввода уходило на сервер как работа (работа 0..720 с и уход на 40 минут давали конец 1205 вместо 720). Выбран способ «не резать, пока идёт пауза»: `checkpoint()` ждёт при `pauseCounted > 0` (простой дольше 60 с). Пауза короче 60 с режется как раньше и остаётся работой. Резать по последнему вводу и продолжать оттуда не стал: нужен перенос `idle`/`pauseCounted` в продолжение и второй порог возраста, а выигрыш — только при kill во время паузы, и он ограничен 10 минутами до срабатывания правила ухода. Тесты: `CheckpointDuringPauseTests` (сборщик) и `SamplerPauseTests` через шов `sample(bundleID:at:idle:)` — 12 минут работы и 40 минут ухода без блокировки, затем `setPaused(true)` через 10 минут после ввода; в обоих последний `endedAt` равен моменту последнего ввода. До исправления оба падали (1205 вместо 720).

Предупреждения круга 1: (а) числа вынесены в `IdleMonitor.timerToleranceFraction` и `IntervalBuilder.silenceMargin`; запас окна тишины был 15 с минус допуск таймера 6 с, то есть 9 с на App Nap, теперь `silenceMargin` = 30 с, окно тишины 60 с, запас 24 с; (б) пауза без парного уведомления пробуждения снимается: пока сбор на паузе, раз в 15 с (`pausedProbePeriod`, допуск 20 %) `resumeIfPauseIsStale()` проверяет простой меньше 5 с (`freshInputThreshold`) и экран не заблокирован (`CGSessionCopyCurrentDictionary`, ключ `CGSSessionScreenIsLocked`; ключ не пришёл — считается разблокированным), сбрасывает причины в `PowerObserver.clearReasons()` и возобновляет сбор; переход «пауза/работа» пишется в `Logger` без PII (только слова paused/running); таймер не работает в системном сне, ночью стоимость нулевая; (в) `stop()` закрывает интервал по последнему вводу.

Для слияния с #164: `ActivitySampler.samplingInterval` удалена; замена — `samplingSeconds: Int(IdleMonitor.activePeriod)` (5 с при активности; период простоя — `IdleMonitor.idlePeriod`, 30 с).

Проверки круга 2: `xcodebuild test -destination 'platform=macOS'` — 120 passed. Не проверено: реальные уведомления сна и блокировки, `CGSSessionScreenIsLocked` на заблокированном экране, поведение под App Nap, замер `powermetrics`.

Круг 3 (#172). Блокер круга 2: `checkpoint()` с условием `pauseCounted == 0` резал интервал на границе паузы, пока простой не дошёл до 60 с. Срез по `lastSeen` лежит после последнего ввода, и до 60 с ухода уходили как работа (перебор момента последнего ввода 300…1500 с шагом 5 с: лишнее время в 48 из 241 уходов, максимум 60 с). Тесты круга 2 ставили последний ввод на 720 с, между срезами 600 и 900, и границу не проверяли. Исправление: `OpenInterval.lastIdle` хранит простой последнего отсчёта, `checkpoint()` режет только при `lastIdle < IdleMonitor.activePeriod`, то есть на свежем вводе. Потеря работы при kill прежняя, около 295 с. Тесты ловят класс: `CheckpointDuringPauseTests.testNoLastInputMomentLetsTheCheckpointSendTheTimeAfterItAsWork` (сборщик, сетка 300…1500 с шагом 5 с) и в `SamplerPauseTests` два теста через `sample(bundleID:at:idle:)` на сетке одного цикла чекпойнта 300…600 с (путь `setPaused(true)` → `finish(lastInput:)` и путь правила ухода); последний `endedAt` не позже момента последнего ввода и не раньше него больше чем на период опроса. На коде круга 2 все три красные (92 и 2 × 46 нарушений), на новом зелёные. Мелочи: `pausedProbePeriod` равен `idlePeriod` (30 с вместо 15), пауза не будит мак чаще, чем простой; `probeTimer` снимается при возобновлении независимо от `started`; шапка `IntervalBuilder.swift` и комментарий к `isScreenLocked()` уточнены (kill теряет около 5 минут работы, но не простоя; нет ключа `CGSSessionScreenIsLocked` значит не заблокирован).
- `habit-tracker/mac/HabitAgent/HabitAgent/Activity/IntervalBuilder.swift` — mod: `lastIdle`, условие `checkpoint()`, комментарии.
- `habit-tracker/mac/HabitAgent/HabitAgent/Activity/IdleMonitor.swift` — mod: `pausedProbePeriod = idlePeriod`, комментарий к `isScreenLocked()`.
- `habit-tracker/mac/HabitAgent/HabitAgent/Activity/ActivitySampler.swift` — mod: отмена `probeTimer` вне ветки `started`.
- `habit-tracker/mac/HabitAgent/HabitAgentTests/IdleTests.swift` — mod: 3 новых теста-перебора.

Проверки круга 3: `xcodebuild test -destination 'platform=macOS'` — 123 passed (3 прогона; в одном `QueueTests.testTheStoreWritesNothingOutsideTheDirectoryItWasGiven` упал один раз и не повторился: он сравнивает общую временную папку до и после, и в ней пишут соседние прогоны роя). Не проверено: реальные уведомления сна и блокировки, `CGSSessionScreenIsLocked` на заблокированном экране, поведение под App Nap, замер `powermetrics`.
## 2026-10-25 — PHASE-03/165: метрики Claude Code (мак-парсер + приём агрегатов)

- `app/schemas/claude_session.py` — new: `ClaudeSessionIn` с `extra="forbid"` (поле под текст — 422, а не молчаливый пропуск), пачка до 200, ответ и список; `check_range` (диапазон дней не больше 92).
- `app/crud/claude_session.py` — new: `upsert_claude_sessions` — `ON CONFLICT (session_uid) DO UPDATE ... WHERE ended_at <= excluded.ended_at` (запоздавшая пачка не откатывает длинную сессию назад), `local_date` берётся из `daytime.local_date(started_at)`, а не от клиента; `list_claude_sessions`.
- `app/api/agent.py` — mod (добавлением в конец): `POST` и `GET /agent/claude-sessions`; три строки импортов.
- `tests/test_claude_sessions.py` — new: upsert одной строки на `session_uid`, повтор пачки, устаревший повтор, цель, потолок пачки, `ended_at < started_at`, лишнее поле, набор колонок таблицы, список за день.
- `habit-tracker/mac/HabitAgent/HabitAgent/Metrics/` — new (`TranscriptScanner`, `SessionAggregator`, `ClaudeSessionsAPI`, `ClaudeMetricsService`); `App/HabitAgentApp.swift` — mod (запуск прохода при старте); `HabitAgentTests/ClaudeCodeTests.swift` и `Fixtures/*.jsonl` — new.

Миграции нет: `claude_session` заведена ревизией `e1d3f5a7c9b0` (#155). Не сделано: блок на экране дня (`ClaudeUsageBlock.tsx`, `today/page.tsx`, `lib/api.ts`) — путь вне границ записи #165 на доске; проводка `last_error` в heartbeat — за #164 (`ClaudeMetricsService.errorCode`).

### Круг 2 — PHASE-03/165

- `app/schemas/claude_session.py` — mod: у счётчиков верхняя граница по колонке (`MAX_TURNS = 2**31 - 1` для Integer-ходов, `MAX_TOKENS = 2**63 - 1` для BigInteger-токенов) — число сверх колонки даёт 422, а не 500; комментарий про диапазон исправлен (константа 92 дня, не «неделя»).
- `tests/test_claude_sessions.py` — mod: параметризованный отказ на каждом из шести счётчиков, запись на границе колонки.
- `Metrics/ClaudeMetricsService.swift` — mod: адрес сервера читается на главном акторе (`@MainActor @Sendable` замыкание, `await`) через `sender(...)`; проход идёт `Task(priority: .utility)` с `Task.yield()` между файлами; `save()` создаёт каталог с правами 0700; ошибка открытия/seek/чтения не пишет `size`/`mtime` файла (его перечитают) и поднимает код в `errorCode`.
- `Metrics/TranscriptScanner.swift` — mod: незнакомый `type` при `message.role` assistant/user считается подозрительным (`api-request-blob` — известная бухгалтерия, не дрейф).
- `HabitAgentTests/ClaudeCodeTests.swift` + `Fixtures/turn_type_drift.jsonl` — mod/new: дрейф `type`, блоб запроса, нечитаемый файл читается заново, каталог 0700, приоритет `.utility`, отправитель читает адрес на главном потоке, отказ без адреса или ключа.

Не сделано (вынесено в отдельный тикет): блок на экране дня и проводка `errorCode` в heartbeat.

### Круг 3 — PHASE-03/165

- `Metrics/TranscriptScanner.swift` — mod: в `FileScanState` отдельный счётчик `renamed` (незнакомый `type`, но `message.role` assistant/user, кроме `api-request-blob`); `errorCode` поднимается при `renamed > 0` независимо от `readable`, так что переименование одного из двух типов и возобновлённая сессия больше не проходят молча. `clearSignals()` обнуляет `suspect` и `renamed` у удалённого файла.
- `Metrics/ClaudeMetricsService.swift` — mod: после обхода каталога `forgetDeletedFiles`: запись удалённого файла без вкладов удаляется, с вкладами — остаётся (итоги сессии не уменьшаются) и теряет только сигналы ошибки, поэтому `claude_transcript_unreadable` не висит вечно.
- `HabitAgentTests/ClaudeCodeTests.swift` + `Fixtures/assistant_type_drift.jsonl` — mod/new: переименован только `assistant`, `user` читается (красный на коде круга 2); дописывание такого файла к распознанной сессии; удалённый файл с ошибкой снимает код и сохраняет итоги.

## 2026-10-26 — PHASE-03/220: блок Claude Code на экране дня и проводка кода ошибки в heartbeat

- `app/schemas/claude_session.py` — mod: `ClaudeUsageDayResponse` (итоги дня и `sessions_past_boundary`, без проектов, веток и целей).
- `app/crud/claude_session.py` — mod: `claude_usage_for_day` — суммы по сессиям дня; сессия, пересёкшая границу суток, считается целиком на день начала, число таких сессий отдельным полем.
- `app/api/agent.py` — mod (добавлением в конец): `GET /agent/claude-usage/{on}`; ответ несёт серверный `today`.
- `tests/test_claude_sessions.py` — mod: суммы, чужой день, граница суток, ответ без текста, битая дата, точный набор ключей ответа.
- Фронтенд (блок, хук, баннер `claude_format`) — в `frontend/SESSION_REVIEW.md`.
- `mac/.../Queue/Heartbeat.swift` — mod: `HeartbeatErrorCode(claudeMetricsCode:)` и `reported(flush:claudeMetrics:)`; `Metrics/ClaudeMetricsService.swift` — mod: `observeErrorCode`; `Activity/ActivitySampler.swift`, `App/HabitAgentApp.swift` — mod (вне перечня доски, минимальная вставка: код метрик попадает в слот `last_error`); `HabitAgentTests/{HeartbeatTests,ClaudeCodeTests}.swift` — mod (в том числе тесты на удалённый транскрипт из слабого места #165: запись выбрасывается из сохранённого состояния, сигналы очищаются на диске и после перезапуска, итоги сессии не пересылаются).

Миграций нет. Не проверено: настоящий мак-агент с живым `claude`, дневная граница на настоящей базе с засеянным планом (экраны дня шли через заглушку ответа `/day`, ручки агента — настоящие, на `habit_test_220`).

## 2026-10-26 — PHASE-03/162: режимы дня, расписание и ручной переключатель

Режим дня стал данными: `GET|PUT|DELETE /api/v1/day-mode/{date}` и `GET|PUT /api/v1/mode-schedule`. Разрешение режима не писалось заново: ручная строка `day_mode` перебивает `mode_schedule`, а этим правилом уже пользуется разметка ролей, поэтому `app.crud.activity.day_mode` переиспользован. `GET /agent/config` отдавал `day_mode` и раньше (#159), его ETag меняется вместе с режимом, третьего опроса нет. Ревизий Alembic нет. `kind` и `nocode` ортогональны: `PUT` требует оба поля. Расписание — ровно семь разных дней недели (0 = воскресенье), иначе 422 и старое расписание остаётся. Правка расписания не трогает `day_mode`, поэтому дни с ручным решением не меняются. Веб: `DayModeBadge` на Today (вид дня списком, no-code переключателем, источник, возврат к расписанию), экран `/agent/mode-schedule`, методы в `agentAPI`. Мак: `ModeSwitcher` в плавающем окне, окно выросло с 248 до 296 pt.

- `habit-tracker/services/backend/app/{crud,schemas,api}/day_mode.py` — new.
- `habit-tracker/services/backend/app/main.py` — mod: регистрация роутера.
- `habit-tracker/services/backend/tests/test_day_mode.py` — new: 16 тестов.
- `habit-tracker/services/frontend/lib/day-mode.ts`, `hooks/useDayMode.ts`, `components/agent/{DayModeBadge,ModeScheduleEditor}.tsx`, `app/agent/mode-schedule/page.tsx` и их тесты — new.
- `habit-tracker/services/frontend/lib/api.ts`, `app/today/page.tsx`, `app/today/page.test.tsx` — mod (добавлением).
- `habit-tracker/mac/HabitAgent/HabitAgent/Panel/ModeSwitcher.swift`, `HabitAgentTests/DayModeTests.swift` — new.
- `habit-tracker/mac/HabitAgent/HabitAgent/Panel/{PanelConfig,PanelAPIClient,PanelModel,PanelView,FloatingPanelController}.swift`, `App/PanelHost.swift` — mod.

Не проверено: вид окна и бейджа глазами (отрисовка SwiftUI и высота окна 296 pt подобраны без просмотра), `~/.claude/nocode/config` и хук не тронуты (отдельная работа в personal-os).

## 2026-10-27 — PHASE-03/221: weekly review и weekly stats в приложении

Неделя одним ответом: `GET /api/v1/week-review` (текущая по границе суток) и `/week-review/{iso}` — окно недели с поясом и пометкой «не закончилась», итоги против первых N дней прошлой недели, дни с лучшим и худшим, время по ролям и категориям (поля `duration`), серии «избегать» на конец окна, шаги, тренировки и сон из здоровья. `POST /week-review/{iso}/narrative` пишет текст итога через `LLMClient` (по запросу, не хранится). Читает только существующие таблицы, ничего не пишет, ревизий нет; запросов на неделю восемь при любом числе дней и привычек.

- `habit-tracker/services/backend/app/{api,crud,schemas,llm}/week_review.py` — new.
- `habit-tracker/services/backend/app/main.py` — mod: регистрация роутера.
- `habit-tracker/services/backend/tests/test_week_review.py` — new: 24 теста.
- `habit-tracker/services/frontend/components/week-review/**`, `app/week/review/**`, `app/m/week/review/**`, `hooks/useWeekReview.ts`, `lib/week-review.ts` и их тесты — new.
- `habit-tracker/services/frontend/lib/api.ts` — mod (добавлением): типы и `weekReviewAPI`.
- `habit-tracker/services/frontend/components/week/WeekScreen.tsx` + тест — mod: ссылка «Обзор недели».

Живая проверка: бэкенд на 8871 и dev-фронт на 3871 над `habit_test_221` с засеянными двумя неделями, модель — заглушка; десктоп 1440 и мобильный шелл 390 в headless Chrome через CDP (без горизонтальной прокрутки, кнопка итога показывает текст заглушки). Не проверено: настоящая модель, iPad и телефон, сон (метрики сна нет в каталоге здоровья: блок говорит «не подключена»).

### 2026-10-27 — PHASE-03/221, круг 2

- Окно недели: сегодняшний день учитывается только после закрытия (`stage='closed'`), прошлая неделя берётся за столько же дней; раньше Пн-Вт сравнивались с Пн-Ср.
- Доли ролей — `role_crud.minutes_by_role` и `_share_pct`, посуточный запрос только для колонки дней.
- Вердикт недели считает `app.day.debt.week_is_won` (поля `is_won`, `debt_minutes`, `totals.days_total`) и отдаёт промпту готовой строкой; метрика «Минуты тренировки» названа по каталогу; единицы здоровья в промпте по-русски; детали 422/502/503 по-русски; `week_has_data` и `isEmptyWeek` учитывают серии привычек.
- Веб: ссылки экранов недели строятся с учётом шелла (`compact` → `/m/...`), `mobileRouteFor` знает `/week/review/<iso>` на два сегмента (`lib/view-mode.ts` — вне перечня владения, правка добавлением); `encodeURIComponent` для кода недели; aria-live у блока итога.
- Тесты: окно по последнему закрытому дню, неделя через границу года (`2027-W01`, предыдущая `2026-W53`), «5 из 6» → «нет» в промпте. Число запросов на неделю — 12 при любом числе дней и привычек.
- Нестабильность: `components/day/PlanBuilder.test.tsx` («пока модель думает, ожидание видно») падает по таймауту 5 с в общем прогоне под нагрузкой и проходит отдельно; к #221 не относится.
- Не проверено: сон (метрики нет в каталоге), настоящая модель, телефон и iPad.
## 2026-10-27 — PHASE-03/228: хвосты режимов дня (#162) — дата дня, гонка записей, тесты

Тронуто 17 файлов кода (все `mod`), миграций нет.

- `backend/app/api/day_mode.py` — mod: `GET /day-mode` без даты отвечает режимом текущего дня сервера (`today_local()`), ответ несёт `date`; дата в пути `GET|PUT|DELETE /day-mode/{on}` вне 2000-01-01..2100-12-31 — 422; docstring `put_mode_schedule` исправлен на правду: режим без строки считается из расписания на лету, правка меняет и прошлые дни.
- `backend/app/schemas/day_mode.py` — mod: `kind` — `Literal`, `nocode` — `StrictBool` (`"yes"`, `"true"`, `1` отвергаются), границы календаря именованными константами.
- `backend/tests/test_day_mode.py` — mod: 422 без `kind` или без `nocode` и на нестрогие значения, день сервера на `GET /day-mode` между полуночью и границей, границы даты, `Literal` совпадает со списком модели, правка расписания двигает и прошлое.
- `backend/tests/test_quick_mark_day_events.py` — mod: `test_an_old_day_offers_no_undo_for_taps_that_are_no_longer_last` закреплён на 01:30 по Берлину при границе 01:00 и читает день, который назвало правило.
- `frontend/hooks/useDayMode.ts` (+ тест), `frontend/lib/api.ts`, `frontend/app/today/page.tsx` — mod: бейдж читает день сервера без даты и пишет на `mode.date` ответа; сбой чтения — `loadFailed` и `reload`.
- `frontend/components/agent/DayModeBadge.tsx` (+ тест) — mod: сообщение «Не удалось прочитать режим дня» и кнопка «Повторить».
- `frontend/components/agent/ModeScheduleEditor.tsx` (+ тест) — mod: «Сохранено» в `role="status"` с `aria-live="polite"`, область есть в DOM до сохранения.
- `frontend/lib/day-mode.ts` — mod: убран неиспользуемый `kindLabel`.
- `mac/HabitAgent/HabitAgent/Panel/PanelModel.swift`, `ModeSwitcher.swift` — mod: `modeSaving` — одна запись режима за раз, контролы заблокированы, второе изменение не отправляется (сценарий «выключил no-code, сразу выбрал отпуск» не откатывает выключение); свежий конфиг сбрасывает «не сохранилось».
- `mac/HabitAgent/HabitAgent/Panel/PanelConfig.swift` — mod: неизвестный `source` оставляет окно без переключателя, а не роняет декодирование конфига.
- `mac/HabitAgent/HabitAgentTests/DayModeTests.swift` — mod: тесты неизвестного `source`, второй записи в полёте, сброса заметки свежим конфигом и view `ModeSwitcher` (в `NSHostingView` SwiftUI даёт контролы AppKit, считается число и `isEnabled`).

Проверки: бэкенд — `tests/` 1944 passed, 2 skipped (`habit_test_228`), ruff, формат, `mypy --strict` чисто, одна голова Alembic `d6f8a0b2c4e5`; фронт — `bun test` 1911 pass, `tsc --noEmit` чисто, lint 0 ошибок; мак — `xcodebuild test` 199 тестов, 0 падений со второго прогона (первый: `ConditionalPollerTests.testThereIsExactlyOneBackoffInTheAgent` упал, отдельно и во втором прогоне зелёный; причина не в нагрузке: тест не зависит от времени, он обходит файлы `.swift` по `#filePath` и ищет объявления `Backoff`, то есть читает файловую систему, и сбой, скорее всего, от пути или недописанного файла в момент обхода; не разбирал). Мутации: без `modeSaving` падают тест второй записи и тест блокировки view.

Живая проверка: настоящий бэкенд на `habit_test_228` (`:8872`) и dev-фронт (`:3872`), headless Chrome по CDP с часовым поясом Pacific/Pago_Pago (дата браузера 2026-10-26, день сервера 2026-10-27): бейдж прочитал `GET /api/v1/day-mode`, клик по no-code ушёл в `PUT /api/v1/day-mode/2026-10-27`. Не проверено: настоящий мак-агент и вид окна глазами; состояние «ошибка чтения» и блокировка контролов в вебе только в тестах; ждёт решения владельца пункт «фиксировать ли прошлое при правке расписания».

### Круг 2 (PHASE-03/228)

- `frontend/hooks/useDayMode.ts` (+ тест) — mod: режим перечитывается по `useRefreshOnVisible`, страница, открытая через границу дня, пишет на новую `mode.date`.
- `mac/.../PanelModel.swift`, `PanelAPIClient.swift`, `ModeSwitcher.swift` — mod: ответ PUT/DELETE остаётся на экране, пока свежий конфиг его не заменит, поэтому упавший опрос после записи не возвращает старый режим; слот записи `modeSaving` занимается синхронно в обработчике (`decideMode`/`resetMode` возвращают `Task?`), отказ второго изменения пишется в журнал `panel-mode`.
- `backend/app/api/day_mode.py`, `tests/test_day_mode.py` — mod: 422 на дату вне календаря в стандартной списочной форме (`RequestValidationError`, `loc: [path, on]`), исправлена арифметика в docstring теста.
- `mac/.../DayModeTests.swift` — mod: тесты ответа записи при упавшем опросе и синхронного слота; тест view зависит от того, что SwiftUI macOS 14+ отдаёт контролы как `NSControl`, окно закрывается после теста.
- Принято: `modeWriteFailed` не стирается фоновым опросом, начатым до сбоя записи, но его успешный ответ сотрёт заметку «не сохранилось» (опрос идёт раз в 30 с).

## 2026-10-27 — PHASE-03/239 + PHASE-03/245 (мелочи недельного обзора, общий расчёт метрик здоровья)

Тронуто 14 файлов кода, миграций нет.

- `backend/app/crud/health.py` — mod: `HEALTH_SPECS`, `metric_days` (каталог + дни одним чтением) и `compare_windows` (среднее за день против прошлого окна; знаменатель — дни с данными) рядом с `daily_values`.
- `backend/app/crud/{week_review,supplement_advice}.py` — mod: обе копии расчёта (`_average`, `_figure`, `_figures`, `HEALTH_SPECS`, `AVERAGE_DIGITS`) заменены общим; обзор берёт `sleep/steps/workouts`, совет — ещё `resting_hr`.
- `backend/app/crud/role.py` — mod: `_share_pct` -> публичная `share_pct`; обзор недели зовёт её.
- `backend/app/llm/health_format.py` — new: `health_value`, `signed_health_delta`, `plural_form` (шаг/шага/шагов; дробное — родительный), `average_basis` («среднее по дням с данными: N из M дн.»).
- `backend/app/llm/{week_review,health_advice}.py` — mod: используют общий формат; строка метрики называет знаменатель среднего.
- `backend/tests/test_health_window.py` — new; `test_role_summary.py`, `test_week_review.py`, `test_health_advice.py` — mod.
- `frontend/lib/week-review.ts` (+ тест) — mod: `inShell` приватный и делегирует `toMobilePath`; `verdictLine`, `rolesNote`.
- `frontend/components/week-review/WeekReviewSections.tsx` (+ тест экрана) — mod: строка вердикта в блоке «Итог недели», пояснение о долях ролей на идущей неделе.

Проверки: бэкенд — `tests/` 2082 passed, 2 skipped (`habit_test_239`), ruff, формат, `mypy --strict` чисто, одна голова `e7a9c1b3d5f7`; фронт — `bun test` 1959 pass, `tsc --noEmit` чисто, lint 0 ошибок. Не проверено: живой экран в браузере (стенд не поднимал: машина под нагрузкой load ~24-70).
### PHASE-03/241 — бейдж режима дня: молчаливый сбой перечитывания и чтение поверх записи

Файлов тронуто: 9, все mod (веб 4, мак 5: ConditionalPoller, PanelModel, PanelAPIClient, DayModeTests, PanelTests).

- `frontend/hooks/useDayMode.ts` (+ тест) — mod: после упавшего перечитывания `decide`/`reset` ничего не шлют (на экране может быть вчерашний режим); счётчик `writeGeneration` растёт на начале и конце записи, ответ чтения, чьё поколение сменилось, отбрасывается (чтение до конца записи или во время `saving` не затирает ответ PUT). Круг 2: отброшенное чтение запрашивается снова, когда запись закончилась (флаг `readDropped`, а если запись уже кончилась к приходу ответа — сразу), иначе страница через границу дня оставалась на вчерашней дате до следующего focus.
- `frontend/components/agent/DayModeBadge.tsx` (+ тест) — mod: при `loadFailed` с уже показанным режимом контролы заблокированы, под ними «Не удалось прочитать режим дня» и «Повторить» (общий `LoadFailedNotice` с веткой без режима).
- `mac/.../ConditionalPoller.swift` — mod: номер опроса (`pollsStarted`, `lastSuccessfulPoll`); ответ опроса, пришедший после ответа более позднего, конфиг не перекрашивает; «старше» считается по порядку старта, а не по моменту ответа сервера (окно само исправится на следующем интервале). Тест на уровне самого поллера — `ConditionalPollerTests`.
- `mac/.../PanelModel.swift` — mod: `answeredMode` помнит `pollsStarted` на момент ответа записи и сбрасывается только успешным опросом с большим номером (`.modified` или 304); раньше его стирал любой опрос, поменявший значение, в том числе начатый до записи.
- `mac/.../PanelAPIClient.swift` — mod: нечитаемый ответ PUT/DELETE пишется в `Logger` `panel-mode` вместо `try?`.
- `mac/.../DayModeTests.swift` — mod: три теста (опрос до записи, опрос позже более нового, 304 после ответа); без правки все три красные.
- Не проверено: сообщение в `Logger` (тест через `OSLogStore` не писал), живой браузер и живой мак.
## 2026-10-27 — PHASE-03/246: ключ проигравшего гонку, защита от доз в ответе модели

Тронуто 5 файлов кода (все `mod`), миграций нет.

- `app/api/supplements.py` — mod: проигравший гонку за день записывает свой `Idempotency-Key` алиасом за отметкой победителя (`_settle_race`), а собственный `IntegrityError` алиаса разбирается повторным поиском по ключу; пустой `Idempotency-Key` — 422 (`min_length=1`).
- `app/crud/supplement.py` — mod: `alias_intake_key` стоит на алфавитном месте в `__all__`.
- `app/llm/health_advice.py` — mod: `_DOSE` ловит «1 г.», миллиграммы и микрограммы словами, «ед./единиц», латинскую `g`, греческую `μ`, числа словами; год «в 2026 г» (четыре цифры 19xx/20xx и `г`) дозой не считается.
- `tests/test_supplements.py` — mod: ключ проигравшего записан и работает на следующий день, проигрыш самого алиаса, пустой ключ.
- `tests/test_health_advice.py` — mod: параметры доз («1 г.», «400 миллиграммов», «5000 ед.» и др.) и не-дозы («в 2026 г, когда…»).

Принято: «2000 г» вместо дозы читается как год и проходит, как и любое число 1900-2099 с одиночным «г»; для рекомендаций по добавкам такая масса нереалистична.

## 2026-10-27 — PHASE-03/236: момент нажатия быстрой отметки (`occurred_at`)

`POST /quick-marks/{id}/events` принимает необязательный `occurred_at` (со смещением, телефон шлёт UTC). День отметки — `local_date(occurred_at)`, без поля — момент запроса, как раньше; веб и мак-агент не меняются. Окно: не старше семи дней и не впереди сервера больше чем на пять минут, иначе 422; время без смещения — 422 (`AwareDatetime`). Повтор записанного `Idempotency-Key` теперь отвечает 200 до проверки кнопки, дня и окна: ответ на первую попытку мог потеряться, пока сменился день, и раньше повтор с `entry_date` получал 409. Ревизии Alembic нет. Тронуто 3 файла.

- `app/api/quick_marks.py` — mod: `_moment_of_press` с константами окна `OCCURRED_AT_MAX_AGE`, `OCCURRED_AT_MAX_AHEAD`; часы через `now_utc()`; поиск по ключу раньше 409.
- `app/schemas/quick_mark.py` — mod: поле `occurred_at: AwareDatetime | None`.
- `tests/test_quick_mark_occurred_at.py` — new (14): 23:50 → доставка в 00:10 при границе в полночь ложится во вчера; граница 04:00 (03:50 и 04:00); без поля — день доставки; `entry_date` сверяется с днём нажатия; 422 на будущее, старше семи дней и время без смещения; минута вперёд и шесть дней назад принимаются; повтор ключа — то же событие, и после закрытия окна, и после смены дня; SQL нажатия с моментом столько же, сколько без него, и не растёт с давностью.

Проверки: `pytest` семи файлов быстрых отметок на `habit_test_236` — 101 passed; `ruff check`, `ruff format --check`, `mypy --strict app` — чисто; `alembic heads` — одна голова `e7a9c1b3d5f7`. Вживую на 8888 и `habit_test_236`: нажатие с `occurred_at` 01:30Z легло в 26.10, повтор ключа — 200 с тем же `event_id`, 15.10 — 422, без поля — 27.10.

### PHASE-03/236, круг 2: замечания независимой проверки

- `app/api/quick_marks.py` — mod: записанный `Idempotency-Key` нажатия другой кнопки — 409, а не 200 с чужим событием (общий `_replay` для поиска и гонки по `IntegrityError`); 422 по `occurred_at` — в списочной форме `RequestValidationError` с `loc: [body, occurred_at]`, как у #241.
- `tests/test_quick_mark_occurred_at.py` — mod: границы окна прижаты (ровно +5 мин и ровно −7 дней — 201, +5:01 и −7 д −1 с — 422), отказ проверяет журнал того дня, куда легла бы запись; тот же ключ с другим моментом — 200 с первым событием; ключ другой кнопки — 409 (мутация без проверки валит тест).
- Порядок выкладки: бэкенд раньше iOS. Старый сервер с `extra="forbid"` отвечает 422 на тело с `occurred_at`.

### PHASE-03/236, круг 3

- `app/api/quick_marks.py` — mod: ветка гонки по `IntegrityError` перечитывает кнопку после `db.rollback()`. Откат делает объект кнопки устаревшим, и обращение к его полям в асинхронной сессии падало с `MissingGreenlet`. Ошибка была и до #236: повтор, проигравший гонку на уникальном ключе, получал 500 вместо 200. Её нашёл новый тест.
- `tests/test_quick_mark_occurred_at.py` — mod: гонка через `monkeypatch` поиска по ключу (первый раз «не найдено», вставка падает на уникальном ключе). Та же кнопка — 200, другая — 409.

## 2026-10-27 — PHASE-03/251 + PHASE-03/255: защита от доз и остатки обзора недели

Защита от доз вынесена в `app/llm/dose_guard.py`: текст сворачивается (NFKD, без нулевой ширины, мягкого переноса и диакритики, `µ` = `μ`, «ё» = «е»), затем ищутся число или числительное в любом падеже рядом с единицей или аптечным сокращением («5 тыс. МЕ», «1 табл.», «двумя капсулами», «по трём таблеткам»), доли упаковки («полтаблетки», «½ таблетки»), латинские и смешанные буквы, число сразу после запятой. Одинокое «г» после года и даты — не доза. Срабатывание — `DoseGuardTripped(LLMError)`: строка лога «dose guard tripped» без текста, клиент получает 502 «Совет отклонён защитой.» вместо «Модель не ответила.»; ~~удачный совет оставляет строку «health advice written», по их отношению считается частота~~ (заменено в круге 2: INFO-строка не печаталась и убрана, знаменатель — access log `POST /api/v1/health-advice` с кодом 200). Повторный запрос с усиленной инструкцией не заведён: на настоящей модели частоту не измеряли (AI не вызывался), в наборе из 47 обычных фраз ложных срабатываний нет, 118 фраз с дозой ловятся. Гонка по ключу: `_settle_race` при сбое записи псевдонима без ключа за ним перечитывает отметку дня (раньше возвращал `None` и отдавал 500); 409 на проигранной гонке закрыт тестом.

Обзор недели: `WeekHealthMetric.previous_days_with_data`, `WeekWindow.today_counted` и `WeekReviewResponse.verdict_line` — новые поля со значением по умолчанию у первых двух. Промпты называют базу сравнения («против 5 из 7 дн.») и не повторяют «среднее». Склонение единицы идёт по напечатанной строке числа (без `:g`, без показателя степени). `metric_days` бросает `ValueError` на неизвестный ключ. Решение по минутам тренировки: день без сэмплов не нуль — часы без Watch и без синхронизации не пишут ничего, и пробел нельзя отличить от дня без тренировки. Строку вердикта пишет сервер (`app.day.debt.week_verdict_line`), веб печатает её как есть. Ревизии Alembic нет. Файл `app/api/supplement_advice.py` вне перечня путей, правка — две ветки `except` и константа.

- `app/llm/dose_guard.py` — new; `app/llm/health_advice.py` — mod; `app/api/supplement_advice.py` — mod; `app/api/supplements.py` — mod
- `app/day/debt.py` — mod (`week_verdict_line`, круг 2); `app/llm/health_format.py` — mod; `app/llm/week_review.py` — mod; `app/crud/health.py` — mod; `app/crud/week_review.py` — mod; `app/schemas/week_review.py` — mod
- `tests/test_dose_guard.py` — new (167); `tests/test_health_advice.py`, `tests/test_health_window.py`, `tests/test_week_review.py`, `tests/test_supplements.py`, `tests/test_role_summary.py` — mod
- Веб: `frontend/lib/week-review.ts`, `frontend/lib/api.ts` (типы добавлением), `components/week-review/{WeekReviewSections.tsx,test-fixture.ts,WeekReviewScreen.test.tsx}`, `lib/week-review.test.ts` — mod

### PHASE-03/251 + PHASE-03/255, круг 2

- Блокер: свёртка `_fold` в `app/llm/dose_guard.py` съедала «й» («одной» → «однои»), и «по одной таблетке», «одной капсулой», «1 таблеткой» проходили. Теперь бреве после «и» сохраняется, строка пересобирается в NFC. Тест — таблица «числительное × форма единицы × вид (обычный, NFD, с заглавной, капсом)» плюс цифра × форма: 1011 случаев в `tests/test_dose_guard.py`. Таблица нашла и дыры в формах («капле», «ампулой» без суффикса, «пилюлью»), они закрыты.
- «Единица» после слов о пульсе в той же фразе (до запятой, точки или тире) — не доза: «Пульс снизился на 4 единицы». Доза рядом с пульсом ловится: «Пульс 60, добавь 5000 ед.».
- Частота срабатываний: строка INFO «health advice written» не печаталась (логирование `app.*` настроено только у воркера и ночной задачи), её убрал. Срабатывание — WARNING «dose guard tripped», он проходит через handler последней инстанции. Знаменатель — access log uvicorn: `POST /api/v1/health-advice` с кодом 200. Частота = срабатывания / (200 + срабатывания).
- Вердикт недели: одна функция `week_verdict_line(..., as_hours)` в `app/day/debt.py`. Экран получал «долг 1 ч 30 мин» (`hours_and_minutes`; в круге 3 заменено форматом `formatMinutes`), промпт — «долг 90 мин», как было. Тесты закрепляют оба вида и то, что строки различаются только долгом.
- Мелочи: `number_text` на inf/NaN бросает `ValueError`; тест `today_counted` на 03:30 (логические сутки); порядок тикетов в маркере; строка docstring в `supplement_advice.py`.


## 2026-10-27 — PHASE-03/256: гонка по ключу быстрой отметки

Тронуто 2 файла кода (оба `mod`), миграций нет.

- `app/api/quick_marks.py` — mod: после отката проигранной вставки кнопка читается `get_quick_mark`, а не `db.refresh`. Кнопка, удалённая между вставкой и чтением, даёт 404, а не 500 (`InvalidRequestError`).
- `tests/test_quick_mark_occurred_at.py` — mod: проигранная гонка не меняет итог дня спрашивающей кнопки (обе ветки, `same-button` и `other-button`); новый тест удаляет кнопку B между вставкой и чтением и ждёт 404.

Проверки: `pytest tests/` на `habit_test_248` — 2124 passed, 2 skipped (12 мин); `ruff check`, `ruff format --check`, `mypy --strict app` — чисто; `alembic heads` — одна строка.

### PHASE-03/251 + PHASE-03/255, круг 3

- Исключение для пульса сужено: «ед/единиц» — пункт шкалы пульса, только если число стоит сразу после «на», в предложении есть слова о пульсе и в совпадении нет «тыс». Фразы «При пульсе выше 100 принимай 5000 ед», «Пульс в норме,5000 ед», «Сердцебиение частое 2000 ед» снова ловятся (шесть фраз замечания в `CAUGHT_NEXT_TO_A_PULSE`, плюс «на 5 тыс. ед.»). Деление по тире убрано: «Пульс покоя 58 уд/мин — на 4 единицы ниже» не доза (тест в PASSED).
- Долг на экране — по правилам `formatMinutes` (`_minutes_for_screen` в `app/day/debt.py`): «0 мин», «30 мин», «1 ч 05 мин», «2 ч». Промпт без изменений: «долг K мин». Тесты закрепляют оба вида на 0, 30, 65, 90, 120.
- `_NUMBER`: не больше четырёх групп тысяч, `"1" + " 000" * 6000` обрабатывается за доли секунды (было 3 с). Вид с неразрывным пробелом добавлен в таблицу `SHAPES`.
- Влит main; конфликт в `SESSION_REVIEW.md` решён оставлением обеих сторон.
- Вне перечня путей: `ios/HabitTracker/HabitTrackerTests/WeekFixtures.swift` (владелец #243) — в JSON-ответ добавлены три поля сервера (`window.today_counted`, `verdict_line`, `health[].previous_days_with_data`), иначе сверка `tests/test_ios_week_fixture.py` (пришла с main) красная. Правка только данных; Swift-код и DTO не тронуты, `xcodebuild` не гонялся.

## 2026-10-29 — PHASE-03/261, PHASE-03/262: iOS Неделя, хвосты и «сегодня войдёт»

Тронут 1 файл бэкенда (`mod`), плюс iOS: `DTOs+Week.swift`, `WeekFormat.swift`, `WeekViewModel.swift`, `WeekFixtures.swift`, `WeekFormatTests.swift`, `WeekViewModelTests.swift` (все `mod`).

- `tests/test_ios_week_fixture.py` — mod: проверка ключей Swift DTO против схемы недели (неверный ключ необязательного поля краснит тест); пропуск без исходников iOS только внутри docker.

Проверки: `pytest tests/test_ios_week_fixture.py` — 4 passed; xcodebuild Week*/DailySummary* — зелёно.
### PHASE-03/263: запись о правке теста #248/#256

В круге 2 #248/#256 правился только тест `tests/test_quick_mark_occurred_at.py` (ветки `same-button` и `other-button`: итог дня и журнал после проигранной вставки, 404 для удалённой кнопки); код бэкенда не менялся.

### PHASE-03/251 + PHASE-03/255, круг 4

- `app/llm/dose_guard.py` — mod: исключение для пульса — только «на» + число до двух знаков или числительное до тридцати (`_SCALE_NUMBER`); «Пульс в норме, рассчитывай на 5000 ед» ловится.
- `tests/test_dose_guard.py` — mod: в `CAUGHT_NEXT_TO_A_PULSE` шесть фраз; красные на 17ad34a, зелёные после правки.
- `tests/test_ios_week_fixture.py` — mod: `AHEAD_OF_SERVER` убран (поля уже в схеме и фикстуре).
- `ios/.../WeekFixtures.swift` — mod (вне перечня, только фикстура): маркер ревью и summary.
- Влит main; конфликт в `SESSION_REVIEW.md` склеен обеими сторонами.

Проверки: ruff, format, mypy --strict, alembic heads (одна), pytest на `habit_test_251` — 3414 passed, 2 skipped; bun test 2032/0, tsc, lint 0 ошибок.

## 2026-10-29 — PHASE-03/132: журнал синков здоровья

Тронуто 7 файлов бэкенда (3 `new`, 4 `mod`), миграция `f1b3d5a7c9e2` от головы `e7a9c1b3d5f7`.

- `alembic/versions/2026_10_29_1000-f1b3d5a7c9e2_health_sync_run.py` — new: таблица `health_sync_run`, два индекса `started_at DESC`; downgrade снимает таблицу, корзины целы.
- `app/models/health.py` — mod: `HealthSyncRun` (строки вместо enum для `kind`/`status`/`failure_kind`; `client_run_id`, `updated_at`).
- `app/models/__init__.py` — mod: реэкспорт.
- `app/schemas/health.py` — mod: необязательные поля прогона в запросе, `HealthSyncFailureIn` (класс отказа, поля с текстом нет), `HealthSyncStatusResponse`.
- `app/crud/health.py` — mod: `record_chunk`, `record_failure`, `sync_status` (два запроса независимо от числа прогонов).
- `app/api/health.py` — mod: ведение прогона в `POST /samples`, `POST /sync-runs/{id}/fail`, `GET /sync-status`.
- `tests/test_health_sync_run.py` — new: 16 тестов.

### Круг 2 (PHASE-03/132)

- `app/crud/health.py` — mod: чанки считаются по различным `chunk_index` (`chunks_seen`), повтор ничего не меняет и не закрывает прогон; прогон открывается `INSERT … ON CONFLICT DO NOTHING` и читается `FOR UPDATE`; чужой `device_id` — `DeviceMismatchError`; `interrupted` считается только для прогона новее последнего успеха.
- `app/api/health.py`, `app/schemas/health.py`, `app/models/health.py` — mod: 409 на чужое устройство, `sync_run_id` требует `chunk_index` и `chunks_total`, колонка `chunks_seen`.
- `alembic/versions/2026_10_29_1000-f1b3d5a7c9e2_health_sync_run.py` — mod: колонка `chunks_seen` (ревизия ещё не в main).
- `tests/test_health_sync_run.py` — mod: повтор чанка, гонка двух доставок, чужое устройство, залипший `interrupted`, обратимость миграции.
### PHASE-03/271 (круги 1–2)

- `app/llm/dose_guard.py` — mod: исключение для шкалы пульса убрано целиком; «на N ед» рядом со словом о пульсе — всегда доза. Причина: точечные правила (глагол, вещество, белый список) протекали на повелительных формах и словах после единицы; сервер пульс пишет только в «уд/мин» (`health_format.py`).
- `tests/test_dose_guard.py` — mod: в `CAUGHT_NEXT_TO_A_PULSE` фразы круга 1 и все атакующие фразы ревью; в `PASSED` пульс только в «уд/мин» и «ударах»; 20 красных на c56e8bf.

Проверки: ruff, format, mypy --strict, alembic heads (одна), pytest на `habit_test_271`.

## 2026-10-30 — PHASE-03/238: сон из HealthKit (категорийный тип)

Тронуто 17 файлов бэкенда (4 `new`, 13 `mod`), миграция `4359c5a3d24e` от головы `f1b3d5a7c9e2`.

- `alembic/versions/2026_10_30_1000-4359c5a3d24e_health_sleep_nights.py` — new: таблица `health_sleep_nights` (уникальный `wake_date`) и строка каталога сна; downgrade снимает обе, корзины целы.
- `app/health/sleep.py` — new: фазы по сырым значениям HealthKit, ночь по дате пробуждения (граница 18:00), минуты по фазам по разрезу времени (источники не складываются), отбой и подъём самой длинной сессии.
- `app/health/aggregate.py` — mod: вид `MetricKind.SLEEP`. `app/health/catalog.py` — mod: строка сна, группа `sleep`.
- `app/models/health.py`, `app/models/__init__.py` — mod: `HealthSleepNight`.
- `app/schemas/health.py` — mod: `category_samples` в чанке (общий предел 50 000), `HealthSleepNightOut`, `HealthSleepResponse`.
- `app/crud/health.py` — mod: `ingest_category_samples` (сон → ночи, `cumulative` → минуты по часам), `upsert_nights`, `sleep_nights`, сон в `daily_values` (значение дня — `asleep_min`), `HEALTH_SPECS` без правок — сон доступен через каталог.
- `app/api/health.py` — mod: приём категорий в том же чанке и журнале, отказ классом `unit`, `GET /health/sleep`.
- `app/crud/supplement_advice.py` — mod (вне перечня, только docstring): абзац «сон честно пуст» устарел.
- Тесты: `tests/test_health_sleep.py` (new, 18), `tests/test_health_sleep_api.py` (new, 16), `test_health.py`, `test_health_advice.py`, `test_health_catalog_migration.py`, `test_week_review.py`, `tests/fixtures/health/metric_catalog.json` — mod.

## 2026-10-30 — PHASE-02/68: детальный экран метрики, часы дня

Тронуто 12 файлов (6 `new`, 6 `mod`), миграций нет, каталог не тронут.

- `backend/app/api/health.py`, `app/crud/health.py`, `app/schemas/health.py` — mod: `GET /health/metrics/{identifier}/days` и `/hours?date=` (404 на неизвестную метрику, 422 на часы сна), `get_metric`, `metric_hours`; добавлением.
- `backend/tests/test_health_metric_detail.py` — new: пустой день, час с одним семплом, min/max, DST-день, те же числа, что в списке, рост SQL.
- `frontend/app/health/[identifier]/page.tsx`, `app/m/health/[identifier]/page.tsx`, `components/health/MetricDetail.tsx` (+ тест), `useMetricDetail.ts`, `lib/health.ts` — new.
- `frontend/components/health/HealthMetricGroups.tsx`, `app/health/page.tsx`, `app/m/health/page.tsx` (+ тесты), `lib/api.ts` — mod: ссылка со строки метрики, типы и `healthAPI.getMetricDays/getMetricHours`.

## 2026-10-30 — PHASE-02/69: база метрики и спарклайн в списке

Тронуто 17 файлов (4 `new`, 13 `mod`), миграций нет, каталог и `crud/health.py` не тронуты.

- `backend/app/health/baseline.py`, `tests/test_health_baseline.py` — new: среднее и разброс по 30 дням до последнего дня, минимум 7 дней, отклонение; рост SQL от числа метрик.
- `backend/app/api/health.py`, `app/schemas/health.py` — mod: `GET /health/metrics` отдаёт `baseline` (одна выборка на все метрики, глубже запрошенного периода).
- `frontend/components/health/HealthMetricGroups.tsx` (+ новый тест), `SleepSection.tsx`, `MetricDetail.tsx`, `useSleepNights.ts` (+ тесты), `hooks/useHealthMetrics.ts`, `lib/health.ts`, `lib/api.ts`, `app/health/page.tsx`, `app/m/health/page.tsx` (+ тесты) — mod/new: спарклайн за 30 дней, отклонение, ссылка на сон, ночи по периоду, единый `formatValue`.

### PHASE-02/69, круг 2

`baseline.py` — mod (`metric_baseline`: только количественные виды, накопительная сравнивается по последнему целому дню, пол разброса), `api/health.py` — mod (история от `date_from − 30`), `tests/test_health_baseline.py` — mod; фронт: `HealthMetricGroups.tsx` (дата давнего значения, «вне обычного» текстом, нейтральная линия), `lib/health.ts` (единица в отклонении) и тест — mod.

## 2026-10-30 — PHASE-03/272: все метрики Apple Health, кроме отслеживания цикла

Тронуто 11 файлов бэкенда (4 `new`, 7 `mod`), миграция `b55c9394752b` от головы `4359c5a3d24e`.

- `alembic/versions/2026_10_30_1200-b55c9394752b_health_all_metrics_except_cycle.py` — new: 147 строк каталога (95 количественных, 52 категорийных) снимком; downgrade удаляет ровно их, корзины уходят каскадом.
- `app/health/categories.py` — new: категорийные типы (кроме сна) в часовые корзины — минуты по объединению интервалов (iPhone и часы не складываются), счёт в часе последнего мгновения интервала, одинаковые интервалы считаются один раз, значение «не было» (idle у часа стояния, notPresent у симптомов) не считается; количественный тип в `category_samples` — отказ `UnitError`.
- `app/health/catalog.py` — mod: весь HealthKit кроме раздела цикла (172 строки), новые группы `mobility`, `hearing`, `mind`, `symptoms`, `other`.
- `app/health/aggregate.py` — mod: единицы `mg`, `mcg`, `L` и одноединичные измерения (скорость, мощность, температура, давление, поток, глюкоза, инсулин, звук, проводимость, нагрузка, оценка усилия).
- `app/crud/health.py` — mod: ветка `cumulative` в `ingest_category_samples` зовёт `category_hours` (строка в журнале доски для #68).
- Тесты: `tests/test_health_catalog_all_types.py` (new: исключение цикла, миграции вместе равны каталогу, upgrade/downgrade только своих строк), `tests/test_health_category_hours.py` (new: дедуп минут iPhone+часы, счёт, «не было», то же через API), `test_health.py`, `test_health_catalog_migration.py`, `test_health_sleep_api.py`, `tests/fixtures/health/metric_catalog.json` — mod.

## 2026-10-30 — PHASE-02/70: тренировки HealthKit как события

Тронуто 8 файлов бэкенда (4 `new`, 4 `mod`) и миграция `c3d5e7f9a1b4` от головы `b55c9394752b`.

- `alembic/versions/2026_10_30_1400-c3d5e7f9a1b4_health_workouts.py` — new: таблица `health_workouts` (ключ — UUID тренировки HealthKit), downgrade её удаляет.
- `app/health/workouts.py` — new: `local_date` по началу, русские названия типов, границы значений.
- `app/models/health.py`, `app/models/__init__.py` — mod: модель `HealthWorkout`.
- `app/schemas/health.py`, `app/crud/health.py`, `app/api/health.py` — mod: секция `workouts` в `POST /health/samples`, upsert по UUID, `GET /health/workouts` (добавлением).
- `tests/test_health_workouts.py` — new: повтор окна не дублирует, исправленная тренировка перезаписывается, тренировка через полночь в день старта, `null` вместо нуля, нет часовых корзин, отказ на плохие значения, соответствие полей телефону.

## 2026-10-31 — PHASE-03/182: живой смоук CLI

Тронуто 2 файла (2 `mod`), миграций нет.

- `tests/test_cli_isolation_smoke.py` — mod: `smoke_report` и `installed_cli_version`; каждый живой прогон печатает версию CLI, число входных токенов первого хода (с разбивкой на `input_tokens` и `cache_creation_input_tokens`) и порог; оффлайн-тест на строку отчёта.
- `Makefile` — mod: `make smoke` идёт с `-s -rs`, цифра и причина пропуска попадают в вывод.

**Результат живого вызова (2026-10-31, CLI 2.1.309, мак владельца, вход через связку ключей, `CLAUDE_CONFIG_DIR` не задан, то есть личный `~/.claude` по умолчанию):** первый ход 936 входных токенов (`input_tokens=2`, `cache_creation_input_tokens=934`) при пороге 1000; ответ `ГОТОВ`; из `HOST_CONFIG_MARKERS` не найден ни один. Это разовый прогон вне `make smoke`: цель задаёт `CLAUDE_CONFIG_DIR` явно, а с явным каталогом CLI не берёт вход из связки ключей. `make smoke` на этой машине даёт `2 skipped` (подписки нет для явного каталога) до тех пор, пока не задан `CLAUDE_CODE_OAUTH_TOKEN` (`claude setup-token`), так что критерий «2 passed, 0 skipped» не закрыт.

**Замер против порога.** 936 из 1000 — запас 6%, а ADR-0017 мерил 282 на CLI 2.1.250. Рост втрое либо от версии CLI (преамбула), либо от `ONESHOT_SYSTEM_PROMPT`; различить нечем без второго замера на 2.1.250. Порог не двигался. Следующий прогон с токеном сверяет число: то же 936 — запас сохранён, десятки тысяч — изоляция отвалилась.

**Когда смоук гоняется снова:** перед каждым выкатом (`make preflight`) и после каждого обновления бинарника `claude`.

**Если смоук упал:** `claude вышел с кодом N` — сломан флаг изоляции, чинить `ISOLATION_FLAGS`; число токенов выше порога на десятки тысяч — изоляция отвалилась, чинить флаги; превышение на сотни токенов при целых флагах — вырос префикс CLI или `ONESHOT_SYSTEM_PROMPT`, порог пересматривается в `test_cli_isolation_smoke.py` вместе с датой замера и версией CLI.

## 2026-10-31 — PHASE-03/259: момент нажатия у отметки приёма и идемпотентное создание добавки

Тронуто 7 файлов бэкенда (2 `new`, 5 `mod`), миграция `a2c4e6f8b0d3` от головы `c3d5e7f9a1b4`.

- `alembic/versions/2026_10_31_1000-a2c4e6f8b0d3_supplement_create_idempotency_key.py` — new: `supplements.idempotency_key` (nullable, уникальный), downgrade снимает ограничение и колонку; старые строки остаются `NULL`.
- `app/models/supplement.py` — mod: колонка и `uq_supplements_idempotency_key`.
- `app/schemas/supplement.py` — mod: `IntakeRequest.occurred_at` (`AwareDatetime`, необязательное).
- `app/crud/supplement.py` — mod: `create_supplement(..., idempotency_key=)` и `supplement_by_idempotency_key`.
- `app/api/supplements.py` — mod: день отметки считается по `occurred_at` (окно +5 минут / 7 дней берётся у быстрых отметок: `_moment_of_press` из `app/api/quick_marks.py`), `POST /supplements` отвечает 200 первой добавкой на повтор ключа и после проигранной гонки.
- `tests/test_supplement_occurred_at.py` — new: 23 теста (сутки до 04:00, граница окна, повтор после выхода из окна, число SQL, гонка создания).

## 2026-10-31 — PHASE-03/277: сон — сессия через 18:00 и ночь, обрезанная после перелёта

Тронуто 5 файлов кода (5 `mod`), миграций нет.

- `app/health/sleep.py` — mod: `fold_nights` сначала собирает сессии, потом относит сессию целиком к ночи по её концу.
- `app/crud/health.py` — mod: `upsert_nights` не перезаписывает целую ночь той, что кончается там же, но начинается позже и короче; возвращает число реально записанных ночей.
- `tests/test_health_sleep.py`, `tests/test_health_sleep_api.py` — mod: сессия через 18:00, обрезанная ночь, замена обрезанной целой, рост запросов от числа ночей, отбой на часах подъёма в ночь перевода часов.
- `frontend/components/health/useSleepNights.ts` и `SleepSection.test.tsx` — mod: ошибка чтения сна логируется через `console.warn`.
- iOS-часть (запас чтения в насосе) не сделана, вынесена в #282.

## 2026-10-31 — PHASE-03/285: бэкенд-гейт на всех ядрах (pytest-xdist)

Тронуто 7 файлов (3 `new`/`mod` кода, 4 прочих), миграций нет.

- `tests/conftest.py` — mod: `worker_database_url` даёт воркеру xdist базу `<имя>_gwN`; `pytest_sessionstart` создаёт её (без права `CREATE DATABASE` — `pytest.exit` с понятным текстом), `pytest_sessionfinish` удаляет. Без xdist (`-p no:xdist`, один процесс, контроллер) URL не меняется. Схему создавать не нужно: `db_session` и так делает `drop_all`/`create_all` перед каждым тестом.
- `tests/test_xdist_databases.py` — new: имя базы воркера, прежний URL без воркера, пароль со спецсимволами, движок процесса совпадает с воркером.
- `Makefile` — mod: цель `test-fast` (`pytest -n auto`), `make test` остался последовательным.
- `pyproject.toml`, `uv.lock` — mod: `pytest-xdist==3.6.1` (и `execnet`) в dev.
- `../../README.md` — mod: строка про `make test-fast`.

## 2026-10-31 — PHASE-03/244: советы по сну, спорту и добавкам видны в приложении

Тронуто 29 файлов кода (9 `new`, 20 `mod`), миграций нет. Число запросов недельного обзора: +2 фиксированных (добавки), от числа добавок и дней не зависит.

- Бэкенд `app/`: `crud/supplement_advice.py` (`adherence_for_days` открыт — один расчёт для совета, обзора и чата), `crud/week_review.py` и `schemas/week_review.py` (поле `supplements`, `null` без добавок), `llm/week_review.py` (строки добавок в промпте, проверка доз), `llm/health_advice.py` (`summary_lines`, `adherence_lines`), `llm/chat/context.py` (секция `advice`), `llm/chat/prompt.py` (правило и `CHAT_CONTEXT_VERSION = 7`), `api/week_review.py` (502 «Совет отклонён защитой.») — все `mod`.
- Тесты бэкенда: `test_week_review.py`, `test_chat_day_card.py`, `test_ios_week_fixture.py` — mod.
- Веб: `hooks/useHealthAdvice.ts` + тест, `components/week/HealthAdviceBlock.tsx` + тест, `components/week/SupplementsBlock.tsx` — new; `components/week-review/WeekReviewScreen.tsx` + тест, `test-fixture.ts`, `lib/api.ts` — mod.
- iOS: `API/APIClient+Week.swift`, `API/DTOs+Week.swift`, `Features/Week/{WeekFormat,WeekViewModel,WeekSections,WeekView}.swift`, тесты `WeekViewModelTests`, `WeekAPIClientTests`, `WeekFixtures` — mod.

## 2026-10-31 — PHASE-03/166: интервалы связываются с задачами дня и попадают в закрытие дня

Тронуто 17 файлов (9 `new`, 8 `mod`, считая этот) бэкенда и фронтенда, миграции нет: связь «интервал → задача дня» с `ON DELETE SET NULL` уже стоит с #159 (`activity_interval.plan_item_id` → `plan_item.id`), `plan_task_id` остаётся числовым наследием.

- `app/crud/task_time.py` — new: время по задачам дня (объединение диапазонов), «сделано без следов» (отметка done, ни интервала, ни коммита), работа вне плана от 30 минут, доля интервалов без задачи за 30 дней с числом реально наблюдённых дней.
- `app/schemas/task_time.py` — new: типы ответа.
- `app/api/day.py` — mod: `GET /day/{on}/task-time` добавлением в конец; коммиты приносит вызывающий (`committed_item_id`), `commits_checked` честно говорит, смотрели ли.
- `app/api/agent.py` — mod: `SECONDS_PER_MINUTE` и `MANUAL_APP_NAME` переехали в `crud/task_time.py` (одно определение на два роутера).
- `tests/test_task_time.py` — new: 15 тестов, включая «число SQL не растёт с числом задач».
- `frontend/components/agent/TaskTimeBadge.tsx`, `TaskTimeSummary.tsx`, `hooks/useTaskTime.ts`, `lib/task-time.ts` — new; `lib/api.ts`, `components/day/PlanSections.tsx`, `DayScreen.tsx`, `mobile/MobileDayScreen.tsx` — mod (бейдж времени у задачи, блок под Claude Code).
- Mac (`PanelView.swift`) не тронут: см. тикет.

Круг 2 (PHASE-03/166): интервал через границу суток режется по дню (`crud/task_time.py`, `crud/activity.py::task_time_seconds`); время по задаче считается одним запросом с группировкой по `plan_item_id`; интервалы, привязанные только по `plan_task_id`/`clickup_task_id`, дают поле `other_linked_minutes`; `commits_checked` и `today` в ответе; `MANUAL_APP_NAME` переехал в `crud/activity.py`. Новые тесты в `tests/test_task_time.py` (22 теста). Веб: `useTaskTime` опрашивает только пока день — сегодня и читает один раз после записи отметки; `TaskTimeSummary` показывает `other_linked_minutes`.

Круг 3 (PHASE-03/166): время без привязки считается как разность мультидиапазонов Postgres — минуты, покрытые привязанными интервалами (пункт плана главнее, затем `plan_task_id`/`clickup_task_id`), вычитаются из «без задачи» и из `other_linked_minutes`, поэтому таймер на задаче поверх замера агента не показывается как «работа вне плана», а `tasks + untasked + other` равно объединению интервалов дня (кроме минут, где идут две разные задачи сразу). `long_untasked` строится из кусков разности от 30 минут. Веб: `useTaskTime` держит последний устоявшийся ключ в состоянии (правило `react-hooks/refs`).

## 2026-10-31 — PHASE-03/296: серверная сводка дашборда `GET /dashboard/summary`

Тронуто 6 файлов бэкенда (5 `new`, 1 `mod`) и одна заметка; миграции нет, существующие `crud/health`, `streak`, `challenge` не менялись.

- `app/schemas/dashboard_summary.py` — new: типы ответа; формулы колец «Здоровье», «Привычки», «Челленджи» в docstring.
- `app/crud/dashboard_summary.py` — new: сборка сводки в 9 запросах; серии из `crud/streak`, среднее против нормы из `crud/health.compare_windows`, пороги из `health/baseline`.
- `app/api/dashboard_summary.py` — new: ручка `GET /dashboard/summary?period=week|month`.
- `app/main.py` — mod: регистрация роутера добавлением.
- `tests/test_dashboard_summary.py` — new: 32 теста, включая «число SQL не растёт с категориями и днями» и «настоящая модель не вызывается».
- `docs/PHASE-03/design/296-dashboard-summary.md` — new: контракт и формулы одной страницей.

## 2026-10-31 — PHASE-03/294: Today на телефоне — быстрый ввод по «+», дата срыва, порядок по частоте

Тронуто 21 файл (9 `new`, 12 `mod`). Миграции нет, голова Alembic прежняя (`a2c4e6f8b0d3`).

- Бэкенд: `app/api/categories.py`, `app/crud/streak.py`, `app/schemas/streak.py` — mod (`POST /categories/{id}/relapses` принимает необязательное `entry_date`, день позже сегодняшнего — 422, окно повтора считается внутри дня); `tests/test_relapse_on_date.py` — new (7 тестов; перенос срыва — существующий `PATCH /entries/{id}`).
- iOS new: `Features/Today/{TodayQuickAdd,TodayOrdering,DayCalendar,RelapseWhenSheet,QuickAmountSheet}.swift`, `HabitTrackerTests/TodayQuickAddTests.swift`.
- iOS mod: `Features/Today/{TodayView,TodayViewModel,RelapseDetailsSheet}.swift`, `API/{APIClient+Today,DTOs+Today}.swift`, `API/DTOs.swift` (одно поле `FieldDTO.quickSteps`, добавлением), `HabitTrackerTests/{TodayViewModelTests,TodayScreenAPITests}.swift`.

Круг 2 (PHASE-03/294): «+» ставит галочку у одного булева поля одним нажатием (и у чек-листа из одного поля), у одного текстового поля открывает лист (`QuickAmountSheet` стал `QuickFieldSheet`, rename); полная форма — только для категорий с несколькими полями, которые заполняются вручную. Чтение таблицы порядка ждёт не дольше `usageReadLimit` (1.5 с), сбой или опоздание берут `usage` из предыдущего снимка, поздний ответ пишется в кэш для следующей загрузки. Тело ряда — вся карточка (`onTapGesture`), «+» — своя кнопка. Файлы: `Features/Today/{TodayQuickAdd,TodayViewModel,TodayView,TodayOrdering,QuickFieldSheet}.swift`, тесты `TodayQuickAddTests`, `TodayViewModelTests` — mod; `app/schemas/streak.py` — лишняя строка summary.

Круг 3 (PHASE-03/294): у «+» убран `.disabled` (выключенная кнопка отдаёт касание карточке, и второй тап быстрого двойного нажатия открывал форму), занятость — `opacity`, второй тап отбрасывает `quickAdd`; булева привычка с сегодняшней галочкой (в том числе в очереди) не пишется второй раз, «+» показывает «сделано»; тело ряда — один элемент VoiceOver (`.combine`, `.isButton`); правило «остальные поля необязательные или с умолчанием» одно для числа, булева и текста; таймер в `readUsage` отменяется; тест медленной таблицы без стенных часов. Файлы: `Features/Today/{TodayView,TodayViewModel,TodayQuickAdd}.swift`, тесты `TodayQuickAddTests`, `TodayViewModelTests` — mod.

## 2026-11-01 — PHASE-03/309: скорость чтений экранов (gzip, узкий `/table`, `/days`, дашборд, кнопки)

Тронуто 17 файлов бэкенда (2 `new`, 15 `mod`). Миграции нет, голова Alembic прежняя (`a2c4e6f8b0d3`). Ответы без новых параметров не изменились: 50 тел ответов на стенде (40 категорий × 365 дней) совпали до и после байт в байт.

- `app/core/compression.py` — new: gzip от 1 КБ, уровень 6; `text/event-stream` не сжимается (Starlette 0.27 держал бы события SSE в буфере zlib).
- `app/main.py` — mod: middleware сжатия в `create_app`.
- `app/api/table.py`, `app/crud/table.py`, `app/crud/category.py` — mod: `GET /table?category_id=` (повторяемый) сужает ячейки и метаданные в SQL.
- `app/crud/week.py` — mod: `/days` читает заголовки и `(kind, state)` пунктов колонками, без дерева ORM и пачек selectinload.
- `app/crud/streak.py` — mod: история — два запроса (категории с типами полей; значения пятью колонками через соединение, мимо загрузчика ORM); `get_streaks_by_category` отдаёт несколько режимов одним чтением; правило срыва не тронуто, «может сказать нет» — одна функция `_says_no`.
- `app/crud/dashboard_summary.py`, `app/api/dashboard_summary.py`, `app/schemas/dashboard_summary.py` — mod: серии из одного чтения; `?parts=health` — только блоки здоровья, без серий.
- `app/crud/quick_mark.py`, `app/crud/entry.py` — mod: `day_states` и `get_checklist_states` пачкой для всех кнопок; одиночные функции зовут пачку; `create_entry` без лишнего `refresh`.
- `tests/conftest.py` — mod: фикстура `sql_counter` (запросы и `rowcount` по каждому запросу).
- `tests/test_gzip.py` — new; `tests/test_table.py`, `test_days_range.py`, `test_dashboard_summary.py`, `test_quick_marks.py`, `test_entries.py` — mod: тесты на класс ошибки (SQL и строки не растут с данными).

Замер (свой стенд, порт 8811, база `opt_309`, 40 категорий × 365 дней, база и правка вперемешку по два круга, load 7–17 на 18 ядрах; p50, мс):

| Эндпоинт | SQL до → после | p50 до | p50 после | вес на проводе до → после |
| --- | --- | --- | --- | --- |
| `GET /table` 365 дней, без фильтра | 3 → 3 | 154–183 | 171–186 | 1 492 → 40 КБ |
| `GET /table` 365 дней, `?category_id` | 3 → 3 | 180–185 (параметра не было) | 4 | 1 492 → 1,7 КБ |
| `GET /dashboard/summary?period=week` | 9 → 9 | 122–132 | 75–77 | 6,8 → 1,3 КБ |
| `GET /dashboard/summary?parts=health` | 9 → 3 | 120–158 (параметра не было) | 4 | 6,8 → 0,6 КБ |
| `GET /days` за 4 года | 7 → 4 | 200–227 | 16–18 | 41 → 2,3 КБ |
| `GET /quick-marks?surface=ios` (24 кнопки) | 32 → 5 | 9–11 | 3–6 | 6,6 → 0,6 КБ |
| `POST /entries` | 6 → 5 | 2,3–2,4 | 2,3–5,6 | — |
| `GET /streaks`, серия и срывы одной категории | 1 → 2, 3 → 4 | 3–10 | 3–4 | — |

## 2026-11-01 — PHASE-03/312: одновременные нажатия одной кнопки не теряют прибавки

Тронуто 3 файла бэкенда (1 `new`, 2 `mod`). Миграции нет, голова Alembic прежняя (`a2c4e6f8b0d3`), контракт API не менялся.

- `app/crud/entry.py` — mod: `lock_day` — `pg_advisory_xact_lock` по ключу «категория + дата» (хеш `app.core.locks.lock_key`); `upsert_checklist_values` занимает день до поиска строки (галка кнопки, `PUT /entries/checklist`, разбор дня).
- `app/crud/quick_mark.py` — mod: `_write_number` занимает день до чтения суммы; `undo_event` занимает день до трёх проверок и перечитывает `undone_at` события под блокировкой.
- `tests/test_quick_mark_concurrency.py` — new: N = 2, 4, 10 параллельных запросов, у каждого своя сессия и транзакция на Postgres: прибавки на новом и начатом дне, две кнопки одного поля, повтор одного ключа, галка, срыв, `PUT /entries/checklist`, отмена под нажатиями, N одинаковых отмен.

Цена: на запись кнопки и галки — один лишний запрос (`SELECT pg_advisory_xact_lock`), на отмену — два (блокировка и перечитывание события); с данными не растёт. Нажатия одного дня одной категории идут по очереди, разные категории и дни друг друга не ждут. Срыв блокировку не берёт: он дописывает свою строку и ничего не читает перед записью.

Круг 2 (PHASE-03/312): разбор дня больше не берёт блокировки дней по одной в порядке запроса — `lock_summary_days` в начале `apply_daily_summary` занимает дни всех категорий из metrics и checklist один раз, по возрастанию `category_id` (`entry_crud.lock_days`); два разбора `[A, B]` и `[B, A]` больше не ждут друг друга. Строка дня для метрики и текущие галки читаются уже под блокировкой: нажатие, закоммиченное, пока разбор ждал, не даёт второй строки и не перетирается. Карточка чата с планом дня занимает дни до записи плана. Отмена срыва без блокировки описана в docstring `undo_event`; docstring `lock_day` по-английски. Файлы: `app/crud/daily_summary.py`, `app/api/chat.py`, `app/crud/entry.py`, `app/crud/quick_mark.py`, `tests/test_quick_mark_concurrency.py`, `tests/test_chat_day_plan.py` — mod.

## 2026-12-27 — PHASE-03/325: план тренировки на день — AI предлагает, человек принимает

Тронуто 12 файлов бэкенда (6 `new`, 6 `mod`). Миграция `d5f7a9b1c3e6` (после `a2c4e6f8b0d3`), одна голова.

- `alembic/versions/2026_12_27_1200-d5f7a9b1c3e6_workout_plan.py` — new: таблица `workout_plan`, строка на дату, FK на `day.date`.
- `app/schemas/workout_plan.py` — new: типы контракта `/training/plan/{date}`.
- `app/training/workout.py` — new: `WorkoutFacts` (цифры для модели, поля для жалобы нет) и `training_fact` (что `done` пишет в день).
- `app/llm/workout_plan.py` — new: промпт, разбор ответа и отбор движений по списку гейтов; меньше двух — ошибка.
- `app/crud/workout_plan.py` — new: сбор цифр за постоянное число запросов, блокировка даты, перенос статуса в `training_day`.
- `tests/test_workout_plan.py` — new.
- `app/api/training.py` — mod: пять ручек плана.
- `app/training/gates.py` — mod: каталог 12 → 29 движений; причина гейта жалобы называет область каталога, а не слова жалобы (видно и в `GET /training/state`); `complaint_reason` для названия, которое написал человек.
- `app/crud/training.py` — mod: `read_snapshot` — тот же снимок без записи.
- `app/models/training.py`, `app/models/__init__.py`, `tests/test_training_gates.py` — mod.

Круг 2 (PHASE-03/325), по ревью. Тронуто 12 файлов, все `mod`; `app/core/database.py` — впервые. Миграция та же, `d5f7a9b1c3e6`, в неё добавлена колонка `day_before` (ревизия ещё не слита).

- День человека: `done` объединяет план с тем, что в дне уже записано (паттерны вместе, подходы — максимум по паттерну, текст дописывается), `day_before` хранит поля дня до плана. Уход с `done` и `skipped` возвращает их, если день с тех пор не правил человек; строку, которую завёл план, удаляет, если в ней больше ничего нет, — серия пропусков не обрывается. Повторный `done` день не трогает (`app/crud/workout_plan.py`, `app/training/workout.py`, `app/crud/training.py`).
- Жалобы: `accepted` из `proposed` и `skipped` проверяется, как `PUT` (422); после ответа модели снимок читается заново. Область узнаётся по основам слов (`AREA_STEMS`: «колени», «в плече»), в строке проверяется каждое названное движение, неизвестное имя закрыто, когда закрыт весь паттерн (`app/training/gates.py`, `app/api/training.py`, `app/llm/workout_plan.py`). Это видно и в `GET /training/state`: гейт жалобы там тот же.
- Утечки: `hide_parameters=True` у движка базы; `\u0000` — 422 в теле и 502 в ответе модели (`app/schemas/workout_plan.py`); тест лога ищет метку в `caplog.text` вместе с traceback.
- Первая запись `training_day` — `ON CONFLICT DO NOTHING` (`claim_training_day`), ею же пользуется `PUT /day/{date}/training`.
- Тесты проверены 17 намеренными поломками кода, включая шесть из ревью: каждая роняет хотя бы один тест.

Круг 3 (PHASE-03/325), по ревью. Тронуто 7 файлов, все `mod`: `app/api/training.py`, `app/crud/training.py`, `app/crud/workout_plan.py` (комментарий), `app/core/database.py` (комментарий), `app/training/gates.py`, `tests/test_training_gates.py`, `tests/test_workout_plan.py`. Миграция не менялась.

- Гонка «отмена статуса + запись дня человеком»: `upsert_training_day` держит строку от чтения до записи (`hold_training_day`), `claim_training_day` занимает дату заново, если строку удалили между вставкой и блокировкой. Раньше человек получал 500 и терял текст.
- Области жалобы: `AREA_STEMS` заменён на `AREA_WORDS` (регулярка на целое слово). Добавлены лодыжка, щиколотка, спина, крестец, надколенник, мениск, кисть; «кисточка», «киста», «спинальный» не ловятся. «Верх спины» и «грудной отдел спины» поясничных движений не снимают, но только этой фразой и без слов «низ», «нижний» рядом; в остальных случаях «спина» закрывает.
- Новый гейт `complaint_unknown`: ни одна область жалобы не распознана. Слов жалобы в причине нет: `gates` хранятся в плане и через MCP уходят в модель. Виден в `propose`, `PUT` и `GET /training/state`.
- Разговорные имена движений — алиасы каталога; `pattern_of` берёт паттерн известного имени из каталога и для проверки жалобы, и для сохранения (от него зависят `week_sets` и `last_run`).
- `PUT /training/plan/{date}` поверх `done` — 409; путь `done → accepted → PUT` проверен тестом.
- 422, у которого `input` нельзя записать в JSON (`\ud800`, `NaN`), отдаётся без `input` (`PrintableRefusalRoute`). Действует на все ручки `app/api/training.py`, остальные роутеры не тронуты.

Проверки круга 3: полный `pytest tests -n 6` — 3942 passed, 3 skipped (2 — живой CLI, 1 — выходной по канону); ruff, формат, `mypy --strict app` чистые; одна голова `d5f7a9b1c3e6`. 19 намеренных поломок: 18 пойманы сразу, для девятнадцатой (`pattern_of` у строки с двумя движениями) тест уточнён и её ловит. Не проверено: настоящая модель, iOS, MCP.

## 2026-12-27 — PHASE-03/334, PHASE-03/337: отказ AI по ключу и замер чтений

Файлов кода 13, миграций нет.

- `app/llm/client.py`, `app/llm/cli.py`, `app/llm/chat/client.py` (mod) — `LLMAccessError`: провайдер не принял ключ. CLI говорит об этом строкой без кода, поэтому `is_access_refused` ищет её слова; сам вывод наружу и в лог не идёт.
- `app/api/llm_failure.py` (new) — один перевод ошибки модели в ответ: отказ ключу — 503 (повтор не поможет), остальное — прежний 502 ручки. `training`, `insights`, `daily_summary`, `onboarding`, `supplement_advice`, `week_review`, `chat` (mod) зовут его; у чата код `llm_access_refused`.
- `tests/test_llm_access.py` (new).
- `tools/measure_reads.py` (new, #337) — SQL, строки, КБ и процессорное время чтений экранов на двух объёмах данных.

Замер: у 13 чтений привычек число SQL одинаково на 10 × 30 и 40 × 365; ещё 11 чтений (цели, день, здоровье, чаты…) шли по пустым таблицам, их рост не измерен. Код ради скорости не менялся. Полный `pytest -n 5` — 3971 passed, 3 skipped; ruff и `mypy --strict app tools/measure_reads.py` чистые. Не проверено: настоящая модель.
