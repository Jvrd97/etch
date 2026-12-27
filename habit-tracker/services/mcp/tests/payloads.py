# [review:need-review] PHASE-03/326
# summary: full answers of the Etch backend, every field of its schemas filled in; everything that must never leave carries the LEAK marker or is one of FORBIDDEN_TEXTS
from __future__ import annotations

from typing import Any

TODAY = "2026-12-27"
TASK_ID = "11111111-1111-4111-8111-111111111111"
STEP_ID = "22222222-2222-4222-8222-222222222222"
PILL_ID = "33333333-3333-4333-8333-333333333333"
SECTION_ID = "44444444-4444-4444-8444-444444444444"
PLAN_ID = "55555555-5555-4555-8555-555555555555"

# Planted in every field the service must drop. One search over a whole answer
# then proves the boundary, including for fields nobody thought of by name.
LEAK = "УТЕЧКА"
COMPLAINT = f"левое плечо {LEAK}"
DOSE = "400 мг"
FORBIDDEN_TEXTS = (LEAK, "плечо", DOSE, "400")

STAMP = "2026-12-27T08:00:00+01:00"


def plan_item(item_id: str, text: str, **over: Any) -> dict[str, Any]:
    return {
        "id": item_id,
        "parent_id": None,
        "ord": 0,
        "kind": "bullet",
        "rigidity": "soft",
        "text_md": f"**{text}** {LEAK}",
        "text_plain": text,
        "starts_at": None,
        "ends_at": None,
        "window_comment": LEAK,
        "code": None,
        "done_criterion": LEAK,
        "why_md": LEAK,
        "plan_md": LEAK,
        "external_ref": {"clickup": LEAK},
        "extra": {"Вход": LEAK},
        "quarter_goal_id": None,
        "unlinked_reason": LEAK,
        "quick_mark_id": None,
        "role_id": None,
        "act_kind": None,
        "category_id": None,
        "field_id": None,
        "target_value": None,
        "carried_from_item_id": None,
        "carry_count": 0,
        "children": [],
        **over,
    }


def day() -> dict[str, Any]:
    """`DayDetailResponse` with every block present and every prose field full."""
    clock = {"start": "19:00:00", "end": "21:00:00"}
    return {
        "day": {
            "date": TODAY,
            "kind": "work",
            "is_nocode": False,
            "opened_at": STAMP,
            "last_touched_at": STAMP,
        },
        "rule": {
            "id": 3,
            "valid_from": "2026-09-01",
            "valid_to": None,
            "timezone": "Europe/Berlin",
            "day_start_hour": 4,
            "work_cap_min": 480,
            "work_hard_cap_min": 540,
            "overtime_lost_min": 600,
            "work_stop_at": "18:00:00",
            "max_work_tasks": 3,
            "max_study_items": 2,
            "tasks_required_ratio": "0.67",
            "overtime_disqualifies": True,
            "wake_at": "06:00:00",
            "work_start": "08:00:00",
            "review_at": "15:40:00",
            "bedtime_max": "22:30:00",
            "free_evening_start": "19:00:00",
            "free_evening_end": "21:00:00",
            "relationship_anchor_required": True,
            "relationship_evening_start": "19:00:00",
            "relationship_evening_end": "21:00:00",
            "workdays": [1, 2, 3, 4, 5],
            "days_off": [7],
            "nocode_days": [6],
            "required_anchors": ["wake"],
            "hard_edge_kinds": ["wake"],
            "anchors": ["wake"],
            "verdict_rule": {"order": ["tasks"]},
            "role_clause_enabled": False,
            "role_clause_roles": "cto",
            "note_md": LEAK,
        },
        "profile": {
            "code": "calm",
            "title": "Спокойный",
            "work_cap_min": 360,
            "valid_to": "2026-12-31",
            "reason": LEAK,
        },
        "day_map": {
            "rule_set_id": 3,
            "edges": [{"kind": "wake", "label": "подъём", "at": "06:00:00"}],
            "free_evening": clock,
            "relationship_evening": clock,
            "relationship_anchor_required": True,
            "work_cap_min": 480,
            "work_hard_cap_min": 540,
            "overtime_lost_min": 600,
            "work_stop_at": "18:00:00",
            "max_work_tasks": 3,
            "max_study_items": 2,
            "anchors": ["wake"],
            "hard_edge_kinds": ["wake"],
            "workdays": [1, 2, 3, 4, 5],
            "days_off": [7],
            "nocode_days": [6],
            "verdict_reasons": ["tasks"],
        },
        "plan": {
            "id": PLAN_ID,
            "day_date": TODAY,
            "title": "Спокойное воскресенье",
            "title_marker": None,
            "lede": LEAK,
            "purpose_md": LEAK,
            "quarter_goal_id": None,
            "counters": [LEAK],
            "condition_tomorrow": LEAK,
            "status": "active",
            "source": "day-open",
            "needs_review": False,
            "fallback_reason": None,
            "created_at": STAMP,
            "updated_at": STAMP,
            "sections": [
                {
                    "id": SECTION_ID,
                    "ord": 0,
                    "title": "Работа",
                    "kind": "work",
                    "role_id": None,
                    "items": [
                        plan_item(
                            TASK_ID,
                            "Собрать MCP-сервис",
                            kind="task",
                            code="W1",
                            starts_at="2026-12-27T09:00:00+01:00",
                            ends_at="2026-12-27T11:00:00+01:00",
                            children=[
                                plan_item(
                                    STEP_ID,
                                    "Написать тест",
                                    kind="step",
                                    parent_id=TASK_ID,
                                )
                            ],
                        ),
                        plan_item(PILL_ID, f"Магний {DOSE} перед сном", ord=1),
                    ],
                }
            ],
            "schedule": [
                {
                    "item_id": TASK_ID,
                    "section_id": SECTION_ID,
                    "code": "W1",
                    "text_plain": f"Собрать MCP-сервис {LEAK}",
                    "kind": "task",
                    "rigidity": "soft",
                    "starts_at": "2026-12-27T09:00:00+01:00",
                    "ends_at": "2026-12-27T11:00:00+01:00",
                    "minutes": 120,
                    "window_comment": LEAK,
                }
            ],
            "overlaps": [],
        },
        "has_plan": True,
        "marks": [
            {
                "item_id": TASK_ID,
                "state": "done",
                "note": f"шло тяжело {LEAK}",
                "marked_at": STAMP,
                "updated_at": STAMP,
                "source": "web",
            }
        ],
        "plan_facts": [
            {
                "item_id": PILL_ID,
                "link": {
                    "category_id": 7,
                    "category_name": LEAK,
                    "category_active": True,
                    "field_id": 9,
                    "field_name": LEAK,
                    "field_type": "number",
                    "unit": "мг",
                    "target_value": 400.0,
                    "state": "ok",
                    "fields": [],
                },
                "entries": [
                    {
                        "entry_id": 1,
                        "entry_date": TODAY,
                        "values": [{"field_id": 9, "value": "400"}],
                        "created_at": STAMP,
                        "updated_at": STAMP,
                    }
                ],
                "total": 400.0,
                "done": True,
                "progress": "met",
            }
        ],
        "task_counts": {
            "planned": 1,
            "done": 1,
            "failed": 0,
            "skipped": 0,
            "pending": 0,
        },
        "notebook": f"Сегодня поссорился и плохо спал {LEAK}",
        "anchors": {
            "day_date": TODAY,
            "anchors": [
                {
                    "kind": "relationship",
                    "title": "Вечер с близкими",
                    "ord": 1,
                    "counts_for_verdict": True,
                    "required_in_nonwork_evening": True,
                    "state": "done",
                    "note": LEAK,
                    "item_id": None,
                    "required_today": True,
                }
            ],
            "done": 1,
            "total": 1,
            "missing": [],
        },
        "training": {
            "day_date": TODAY,
            "patterns": ["pull"],
            "heavy_patterns": [],
            "planned_md": LEAK,
            "done_md": LEAK,
            "skipped": False,
            "outdoor_done": True,
            "near_failure": False,
            "note_md": COMPLAINT,
            "minimum_md": LEAK,
            "minimum_item_id": None,
            "sets": {"pull": 4},
        },
        "summary": {
            "day_date": TODAY,
            "closed": True,
            "stage": "closed",
            "reviewed_at": STAMP,
            "review_skipped": False,
            "rule_set_id": 3,
            "verdict": "won",
            "verdict_reason": "",
            "verdict_override": True,
            "verdict_override_note": LEAK,
            "anchors_done": 1,
            "anchors_total": 1,
            "tasks_done": 1,
            "tasks_total": 1,
            "work_minutes": 120,
            "streak_after": 5,
            "wrote_from_scratch": None,
            "education_debt": None,
            "reviewed_today": None,
            "body_md": f"Итог дня прозой {LEAK}",
            "missing_data": [],
            "missing_anchors": [LEAK],
            "source": "close",
            "verdict_origin": "none",
            "clauses": [{"code": "tasks", "passed": True, "detail": LEAK}],
        },
        "work": {
            "day_date": TODAY,
            "intervals": [
                {
                    "id": PLAN_ID,
                    "day_date": TODAY,
                    "started_at": STAMP,
                    "ended_at": None,
                    "running": True,
                    "minutes": 120,
                    "source": "agent",
                    "mode": "work",
                    "auto_started_at": None,
                    "auto_ended_at": None,
                    "app_bundle_id": LEAK,
                    "note": LEAK,
                    "edited_at": None,
                }
            ],
            "work_minutes": 120,
            "running": True,
        },
    }


def quick_marks() -> list[dict[str, Any]]:
    def button(number: int, label: str, **over: Any) -> dict[str, Any]:
        return {
            "id": number,
            "label": label,
            "category_id": number,
            "field_id": number * 10,
            "kind": "increment",
            "step": 10.0,
            "unit_label": "раз",
            "icon": None,
            "color": None,
            "hotkey": None,
            "order": number,
            "show_in_agent": True,
            "is_active": True,
            "entry_date": TODAY,
            "today_total": 60.0,
            "done": True,
            "planned": False,
            "plan_item_id": None,
            **over,
        }

    return [
        button(1, "Отжимания"),
        button(2, f"Магний {DOSE}", step=400.0, unit_label="мг", today_total=400.0),
        button(3, "Омега", kind="set_value", step=400.0, unit_label=None),
        button(4, "Срыв", kind="relapse", step=None, unit_label=None, today_total=None),
    ]


def categories() -> list[dict[str, Any]]:
    names = {1: "Отжимания", 2: "Магний", 3: "Добавки", 4: "Сладкое"}
    return [
        {
            "id": number,
            "name": name,
            "description": LEAK,
            "icon": None,
            "color": None,
            "display_mode": "form",
            "streak_mode": "avoid" if number == 4 else "build",
            "group": LEAK,
            "show_in_today": None,
            "primary_field_id": None,
            "is_active": True,
            "created_at": STAMP,
            "updated_at": STAMP,
            "fields": [],
        }
        for number, name in names.items()
    ]


def streaks(mode: str) -> list[dict[str, Any]]:
    numbers = [4] if mode == "avoid" else [1, 2, 3]
    return [
        {
            "category_id": number,
            "streak_mode": mode,
            "current_streak": 5,
            "best_streak": 9,
            "last_relapse_date": "2026-12-20" if mode == "avoid" else None,
        }
        for number in numbers
    ]


def week() -> dict[str, Any]:
    totals = {
        "closed_days": 6,
        "won_days": 4,
        "lost_days": 2,
        "tasks_done": 9,
        "tasks_total": 12,
        "plan_pct": 75,
        "anchors_done": 20,
        "anchors_total": 24,
        "work_minutes": 1800,
        "role_minutes": 1200,
        "days_total": 6,
        "day_streak_end": 2,
    }
    return {
        "window": {
            "iso_code": "2026-W52",
            "starts_on": "2026-12-21",
            "ends_on": TODAY,
            "timezone": "Europe/Berlin",
            "day_start_hour": 4,
            "is_complete": False,
            "counted_days": 6,
            "today_counted": False,
            "as_of": "2026-12-26",
            "previous_iso_code": "2026-W51",
            "next_iso_code": "2026-W53",
            "compared_days": 6,
        },
        "totals": totals,
        "previous_totals": totals,
        "delta": {
            "won_days": 1,
            "tasks_done": 2,
            "plan_pct": 5,
            "work_minutes": -30,
            "role_minutes": 0,
        },
        "debt_minutes": 0,
        "is_won": None,
        "verdict_line": "Неделя идёт: 4 из 6 дней выиграны.",
        "days": [
            {
                "date": "2026-12-21",
                "weekday": 0,
                "counted": True,
                "verdict": "won",
                "tasks_done": 2,
                "tasks_total": 2,
                "plan_pct": 100,
                "work_minutes": 300,
                "role_minutes": 200,
                "streak_after": 3,
            }
        ],
        "best_day": "2026-12-21",
        "worst_day": None,
        "roles": [
            {
                "role_id": 1,
                "role_code": "cto",
                "title": "CTO",
                "minutes": 600,
                "share_pct": 50,
                "target_share_pct": 40,
                "previous_minutes": 500,
                "delta_minutes": 100,
            }
        ],
        "categories": [
            {
                "category_id": 5,
                "name": "Чтение",
                "minutes": 90,
                "previous_minutes": 60,
                "delta_minutes": 30,
                "entry_days": 3,
                "previous_entry_days": 2,
            }
        ],
        "habit_streaks": [
            {
                "category_id": 4,
                "name": "Сладкое",
                "current_streak": 5,
                "relapses": 1,
            }
        ],
        "health": [
            {
                "key": "steps",
                "name": "Шаги",
                "unit": "count",
                "available": True,
                "total": 60000.0,
                "avg_per_day": 10000.0,
                "days_with_data": 6,
                "previous_days_with_data": 6,
                "previous_avg_per_day": 9000.0,
                "delta_avg_per_day": 1000.0,
                "daily": [10000.0, None],
            }
        ],
        "supplements": {
            "planned": 6,
            "taken": 5,
            "pct": 83,
            "enough_data": True,
            "days": [{"date": TODAY, "planned": 1, "taken": 1}],
            "supplements": [
                {
                    "supplement_id": 1,
                    "name": f"Магний {DOSE} {LEAK}",
                    "planned_days": 6,
                    "taken_days": 5,
                }
            ],
        },
    }


def summary() -> dict[str, Any]:
    return {
        "period": "week",
        "from": "2026-12-21",
        "to": TODAY,
        "today": TODAY,
        "scores": {
            "health": {"value": 82, "label": "good", "basis_days": 7},
            "habits": {"value": 75, "done": 9, "total": 12},
            "challenges": {"done": 1, "total": 2},
        },
        "streaks": [
            {
                "category_id": 1,
                "name": "Отжимания",
                "kind": "build",
                "current": 5,
                "best": 9,
                "days": [True, None, False],
            }
        ],
        "health": [
            {
                "identifier": "HKQuantityTypeIdentifierStepCount",
                "label": "Шаги",
                "value": 10000,
                "unit": "count",
                "baseline_delta": 500,
                "higher_is_better": True,
            }
        ],
        "bests": [
            {
                "identifier": "HKQuantityTypeIdentifierStepCount",
                "label": "Шаги",
                "value": 15000,
                "unit": "count",
                "date": "2026-12-24",
                "is_record": True,
            }
        ],
        "workouts": {
            "weeks": [{"week_start": "2026-12-21", "count": 3, "minutes": 120}],
            "total": 3,
            "delta_vs_previous": 1,
        },
        "insight": {
            "text": f"«Магний {DOSE}» — 5 дн. подряд (лучший результат 9).",
            "generated_at": STAMP,
        },
    }


def health_metrics() -> dict[str, Any]:
    def metric(identifier: str, name: str, days: list[Any]) -> dict[str, Any]:
        return {
            "identifier": identifier,
            "display_name": name,
            "group": "activity",
            "kind": "cumulative",
            "canonical_unit": "count",
            "days": days,
            "baseline": {
                "mean": 9000.0,
                "stddev": 500.0,
                "days": 28,
                "day": TODAY,
                "deviation": 1000.0,
                "outside_typical": True,
            },
        }

    day_value = [{"date": TODAY, "value": 10000.0}]
    return {
        "metrics": [
            metric("HKQuantityTypeIdentifierStepCount", "Шаги", day_value),
            metric("HKQuantityTypeIdentifierHeartRate", "Пульс", []),
            # Not on the list of metrics the service hands out.
            metric("HKQuantityTypeIdentifierInsulinDelivery", LEAK, day_value),
        ]
    }


def health_sleep() -> dict[str, Any]:
    return {
        "nights": [
            {
                "date": TODAY,
                "bedtime": "2026-12-26T23:40:00+01:00",
                "wake_time": "2026-12-27T07:10:00+01:00",
                "in_bed_min": 450.0,
                "asleep_min": 420.0,
                "awake_min": 30.0,
                "core_min": 240.0,
                "deep_min": 70.0,
                "rem_min": 110.0,
                "unspecified_min": 0.0,
            }
        ]
    }


def health_workouts() -> dict[str, Any]:
    return {
        "workouts": [
            {
                "id": PLAN_ID,
                "activity_type": "running",
                "activity_label": "Бег",
                "date": TODAY,
                "start": "2026-12-27T08:00:00+01:00",
                "end": "2026-12-27T08:30:00+01:00",
                "duration_min": 30.0,
                "energy_kcal": 320.0,
                "distance_m": 5000.0,
                "avg_heart_rate": 150.0,
                "max_heart_rate": 171.0,
            }
        ]
    }


def workout_plan(**over: Any) -> dict[str, Any]:
    """`WorkoutPlan` of #325; the reasons quote the complaint, as the gates do."""
    reason = f"открытая жалоба «{COMPLAINT}»: подтягивания нагружает эту область"
    return {
        "date": TODAY,
        "status": "proposed",
        "source": "ai",
        "title": "Ноги и кор",
        "minutes": 40,
        "why": "Сон 7 часов, ноги отдыхали три дня",
        "rir": "RIR 2-3",
        "volume_factor": 1.0,
        "exercises": [
            {
                "name": "присед",
                "pattern": "legs",
                "sets": 3,
                "reps": "6-8",
                "weight_kg": 40.0,
                "note": f"беречь поясницу {LEAK}",
                "done_sets": 0,
            }
        ],
        "excluded": [
            {"exercise": "подтягивания", "gate": "complaint", "reason": reason}
        ],
        "gates": [{"code": "complaint", "reason": reason}],
        "updated_at": STAMP,
        **over,
    }
