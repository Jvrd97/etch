# [review:need-review] PHASE-03/326
# summary: an Etch backend stand-in over HTTP — serves the payloads behind X-API-Key, keeps every request it got, honours Idempotency-Key and lets a test replace any answer; `python -m tests.fake_backend` serves it for a live run
from __future__ import annotations

import json
from dataclasses import dataclass, field
from typing import Any

from starlette.applications import Starlette
from starlette.requests import Request
from starlette.responses import JSONResponse, Response
from starlette.routing import Route

from tests import payloads

API_KEY = "backend-key-for-tests"
PREFIX = "/api/v1"


@dataclass(frozen=True)
class Seen:
    method: str
    path: str
    query: dict[str, str]
    headers: dict[str, str]
    body: Any


@dataclass
class FakeBackend:
    seen: list[Seen] = field(default_factory=list)
    # "METHOD /path" -> (status, body) used instead of the usual answer.
    answers: dict[str, tuple[int, Any]] = field(default_factory=dict)
    plan: dict[str, Any] | None = field(default_factory=payloads.workout_plan)
    events: dict[str, int] = field(default_factory=dict)

    def __post_init__(self) -> None:
        self.app = Starlette(
            routes=[
                Route(
                    "/{path:path}",
                    self._handle,
                    methods=["GET", "POST", "PUT", "PATCH", "DELETE"],
                )
            ]
        )

    @property
    def writes(self) -> list[Seen]:
        return [one for one in self.seen if one.method != "GET"]

    async def _handle(self, request: Request) -> Response:
        if not request.url.path.startswith(f"{PREFIX}/"):
            return JSONResponse({"detail": "Not Found"}, 404)
        raw = await request.body()
        path = request.url.path.removeprefix(PREFIX)
        body = json.loads(raw) if raw else None
        self.seen.append(
            Seen(
                request.method,
                path,
                dict(request.query_params),
                dict(request.headers),
                body,
            )
        )
        if request.headers.get("x-api-key") != API_KEY:
            return JSONResponse({"detail": "Missing or invalid API key"}, 401)
        prepared = self.answers.get(f"{request.method} {path}")
        if prepared is not None:
            return JSONResponse(prepared[1], prepared[0])
        status, answer = self._answer(request, path, body)
        return JSONResponse(answer, status)

    def _answer(self, request: Request, path: str, body: Any) -> tuple[int, Any]:
        parts = path.strip("/").split("/")
        match (request.method, parts):
            case ("GET", ["day"] | ["day", _]):
                return 200, payloads.day()
            case ("PUT", ["day", _, "marks", item_id]):
                return 200, {
                    "item_id": item_id,
                    "state": body["state"],
                    "note": body.get("note"),
                    "marked_at": payloads.STAMP,
                    "updated_at": payloads.STAMP,
                    "source": body["source"],
                }
            case ("GET", ["quick-marks"]):
                return 200, payloads.quick_marks()
            case ("POST", ["quick-marks", "events", event_id, "undo"]):
                return 200, {
                    "event_id": int(event_id),
                    "quick_mark_id": 1,
                    "entry_date": payloads.TODAY,
                    "undone_at": payloads.STAMP,
                    "today_total": 50.0,
                    "done": True,
                }
            case ("POST", ["quick-marks", mark_id, "events"]):
                return self._record(mark_id, request.headers["idempotency-key"])
            case ("GET", ["categories"]):
                return 200, payloads.categories()
            case ("GET", ["streaks"]):
                return 200, payloads.streaks(request.query_params["streak_mode"])
            case ("GET", ["week-review"] | ["week-review", _]):
                return 200, payloads.week()
            case ("GET", ["dashboard", "summary"]):
                return 200, payloads.summary()
            case ("GET", ["health", "metrics"]):
                return 200, payloads.health_metrics()
            case ("GET", ["health", "sleep"]):
                return 200, payloads.health_sleep()
            case ("GET", ["health", "workouts"]):
                return 200, payloads.health_workouts()
            case ("GET", ["training", "plan", on]):
                return 200, {
                    "date": on,
                    "plan": self.plan,
                    "allowed_exercises": [{"name": "присед", "pattern": "legs"}],
                }
            case ("POST", ["training", "plan", on, "propose"]):
                return 200, payloads.workout_plan(date=on)
            case ("PUT", ["training", "plan", on]):
                exercises = [{**one, "done_sets": 0} for one in body["exercises"]]
                return 200, payloads.workout_plan(
                    date=on,
                    status="accepted",
                    source=body["source"],
                    title=body["title"],
                    exercises=exercises,
                )
            case ("PUT", ["training", "plan", on, "progress"]):
                if self.plan is None:
                    return 404, {"detail": "нет плана"}
                exercises, done = self.plan["exercises"], body["done_sets"]
                if len(done) != len(exercises):
                    return 422, {"detail": "не та длина"}
                self.plan["exercises"] = [
                    {**one, "done_sets": count}
                    for one, count in zip(exercises, done, strict=True)
                ]
                return 200, {**self.plan, "date": on}
            case ("POST", ["training", "plan", on, "status"]):
                if self.plan is None:
                    return 404, {"detail": "нет плана"}
                return 200, {**self.plan, "date": on, "status": body["status"]}
        return 404, {"detail": f"no such route in the fake: {path}"}

    def _record(self, mark_id: str, key: str) -> tuple[int, Any]:
        replayed = key in self.events
        event_id = self.events.setdefault(key, 100 + len(self.events))
        return (200 if replayed else 201), {
            "event_id": event_id,
            "quick_mark_id": int(mark_id),
            "entry_id": 77,
            "entry_date": payloads.TODAY,
            "occurred_at": payloads.STAMP,
            "today_total": 60.0,
            "done": True,
        }


if __name__ == "__main__":
    import sys

    import uvicorn

    uvicorn.run(FakeBackend().app, host="127.0.0.1", port=int(sys.argv[1]))
