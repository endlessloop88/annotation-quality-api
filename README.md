# Annotation Quality API
![CI](https://github.com/endlessloop88/annotation-quality-api/actions/workflows/ci.yml/badge.svg)

A small backend service that tracks **data-annotation tasks, submissions and reviews**, and reports
**quality metrics** (approval rate, rework rate, average score) per annotator and per project.

It models the review workflow used on AI data-labeling and evaluation projects: an annotator submits a
label for a task, a reviewer accepts it, asks for rework or rejects it, and the service keeps score.

**Stack:** Python 3.12 · FastAPI · SQLAlchemy 2 · Pydantic v2 · PostgreSQL (SQLite for local use) ·
pytest · Docker · GitHub Actions

## Features

- Annotators, tasks (grouped by project and guideline version), submissions and reviews
- A clear **review state machine**: `submitted → accepted | rework | rejected`
- A task can be submitted again **only after a "rework" review** (each retry increments `attempt`)
- A submission is reviewed **exactly once**
- Metrics per annotator and per project, computed in SQL
- Input validation (score `0–100`, decision enum) and consistent error responses (`404`, `409`, `422`)
- Interactive API docs at `/docs` (OpenAPI)

## Quick start

```bash
python3 -m venv .venv
source .venv/bin/activate
pip install -r requirements-dev.txt

pytest -q                         # run the tests
uvicorn app.main:app --reload     # start the API on http://127.0.0.1:8000
```

Open <http://127.0.0.1:8000/docs> to try the endpoints.

### With Docker (PostgreSQL)

```bash
docker compose up --build
```

The API is then available on <http://localhost:8000>. The database schema is created by Alembic
migrations, which run automatically when the container starts. The database URL is read from the
`DATABASE_URL` environment variable (SQLite is used when it is not set).

## Database migrations

The schema is managed with [Alembic](https://alembic.sqlalchemy.org/) instead of `create_all()` at startup.

```bash
docker compose up --build                       # applies all migrations on start
docker compose exec api alembic current         # shows the applied revision (0001 (head))
docker compose exec api alembic check           # fails if the models and migrations differ
```

To change the schema, edit `app/models.py`, then generate and review a new revision:

```bash
docker compose exec api alembic revision --autogenerate -m "describe the change"
docker compose exec api alembic upgrade head
```

`alembic check` proves that the migration history produces exactly the schema the models describe.

## Example workflow

```bash
# 1. create an annotator and a task
curl -X POST localhost:8000/annotators -H "Content-Type: application/json" -d '{"name": "alice"}'
curl -X POST localhost:8000/tasks -H "Content-Type: application/json" \
     -d '{"project": "sentiment", "prompt": "Label the sentiment of: I love this!"}'

# 2. the annotator submits a label
curl -X POST localhost:8000/submissions -H "Content-Type: application/json" \
     -d '{"task_id": 1, "annotator_id": 1, "content": "positive"}'

# 3. a reviewer decides: accepted | rework | rejected
curl -X POST localhost:8000/submissions/1/review -H "Content-Type: application/json" \
     -d '{"reviewer": "reviewer1", "decision": "accepted", "score": 95}'

# 4. read the quality metrics
curl localhost:8000/annotators/1/metrics
curl localhost:8000/projects/sentiment/metrics

# 5. rank reviewers (SQL window function), only those with at least 2 reviews
curl "localhost:8000/reviewers/stats?min_reviews=2"
```

Example metrics response:

```json
{
  "submissions": 4, "reviewed": 4,
  "accepted": 2, "rework": 1, "rejected": 1, "pending": 0,
  "approval_rate": 50.0, "rework_rate": 25.0, "average_score": 55.0
}
```

Example reviewer ranking response (`RANK() OVER (ORDER BY AVG(score) DESC)`; ties share a rank, and the `min_reviews` filter is applied before ranking):

```json
[
  {"reviewer": "ayse", "reviews": 2, "accepted": 2, "rework": 0, "rejected": 0,
   "approval_rate": 100.0, "average_score": 80.0, "rank": 1},
  {"reviewer": "mehmet", "reviews": 2, "accepted": 0, "rework": 1, "rejected": 1,
   "approval_rate": 0.0, "average_score": 30.0, "rank": 2}
]
```

## Endpoints

| Method | Path | Purpose |
|---|---|---|
| POST | `/annotators` | Create an annotator |
| GET | `/annotators/{id}` | Read an annotator |
| GET | `/annotators/{id}/metrics` | Quality metrics for one annotator |
| POST | `/tasks` | Create a task |
| GET | `/tasks/{id}` | Read a task |
| POST | `/submissions` | Submit (or resubmit after rework) |
| GET | `/submissions/{id}` | Read a submission |
| POST | `/submissions/{id}/review` | Review a submission once |
| GET | `/projects/{project}/metrics` | Quality metrics for a project |
| GET | `/reviewers/stats` | Reviewer ranking by average score (`?min_reviews=N`) |
| GET | `/health` | Health check |

## Metric definitions

- **reviewed** = accepted + rework + rejected (pending submissions are not counted)
- **approval_rate** = accepted / reviewed × 100
- **rework_rate** = rework / reviewed × 100
- **average_score** = mean review score, `null` when nothing has been reviewed

## Project structure

```
app/
  main.py       application and error handlers
  routes.py     HTTP endpoints
  services.py   business rules and metrics (no HTTP code)
  models.py     SQLAlchemy models
  schemas.py    Pydantic request/response models
  database.py   engine, session, DATABASE_URL handling
alembic/        migration environment and versions (0001 = initial schema)
alembic.ini     Alembic configuration
tests/          pytest suite (in-memory SQLite per test)
```

## Testing and CI

The tests cover the workflow rules (single review, resubmission only after rework), the metric
calculations and input validation. Every push and pull request runs `pytest` and builds the Docker
image in GitHub Actions (`.github/workflows/ci.yml`), so a broken Dockerfile fails the build.

## Design notes

- Business rules live in `services.py`, so they can be tested without going through HTTP.
- Domain errors (`NotFoundError`, `ConflictError`) are translated to HTTP status codes in one place.
- Metrics are aggregated with SQL (`COUNT`, `AVG`) instead of loading rows into Python.
- A unique constraint on `(task_id, annotator_id, attempt)` protects the retry rule at database level.


## Known limitations and next steps

- **No authentication yet.** Anyone who can reach the API can create reviews. Next: API-key or JWT
  authentication with separate annotator and reviewer roles.
- **List endpoints are not paginated.** Fine for a demo, not for large tables. Next: `limit`/`offset`
  (or keyset) pagination and filters.
- **Metrics are computed on request.** This is fine at this size. At larger scale they could be
  precomputed (materialized view or scheduled job). See the performance notes for where an index
  helps and where a full aggregate still scans the table.
- **Metrics over time** (weekly trends) are not implemented.

## Development notes

I designed the domain model and the review rules, and wrote the tests to match them. The code was
written with AI-assisted tooling and reviewed and run locally by me.

## Performance notes

`reviews.reviewer` is indexed (Alembic migration `0002`). To see what the index does and does not help with, run the demo against the docker-compose PostgreSQL:

    docker compose exec -T db psql -U postgres -d annotation < docs/explain_demo.sql

Results on a local demo database with 100,000 reviews and about 500 reviewers (a small local test, not a production benchmark):

| Query | Plan | Execution time |
|---|---|---|
| `WHERE reviewer = 'reviewer_7'`, no index | Seq Scan | 3.4 ms |
| Same query, with index | Bitmap Index Scan | 0.14 ms |
| `GROUP BY reviewer` over all rows (like `/reviewers/stats`) | Seq Scan | 13.8 ms |

Takeaway: the index helps selective filters on one reviewer. A full aggregate over every reviewer still has to read the whole table, so the index does not change that plan.
