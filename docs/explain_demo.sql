-- Demo: when does an index on reviews.reviewer help?
-- Run against the docker-compose PostgreSQL:
--   docker compose exec -T db psql -U postgres -d annotation < docs/explain_demo.sql
-- (user and database names come from docker-compose.yml)

-- 1. Seed 100k submissions and reviews (demo database only).
INSERT INTO annotators (name, created_at)
SELECT 'demo_' || g, now() FROM generate_series(1, 100) g
ON CONFLICT (name) DO NOTHING;

INSERT INTO tasks (project, guideline_version, prompt, created_at)
SELECT 'demo', 'v1', 'demo prompt ' || g, now() FROM generate_series(1, 1000) g;

INSERT INTO submissions (task_id, annotator_id, content, attempt, status, created_at)
SELECT t.id, a.id, 'demo', 1, 'accepted', now()
FROM (SELECT id FROM tasks WHERE project = 'demo') t
JOIN (SELECT id FROM annotators WHERE name LIKE 'demo_%') a ON true
LIMIT 100000
ON CONFLICT DO NOTHING;

INSERT INTO reviews (submission_id, reviewer, decision, score, created_at)
SELECT s.id, 'reviewer_' || (s.id % 500), 'accepted', (s.id % 101), now()
FROM submissions s
WHERE NOT EXISTS (SELECT 1 FROM reviews r WHERE r.submission_id = s.id);

ANALYZE reviews;

-- 2. Selective filter: one reviewer out of ~500. Compare with and without the index.
DROP INDEX IF EXISTS ix_reviews_reviewer;
EXPLAIN (ANALYZE, BUFFERS) SELECT count(*), avg(score) FROM reviews WHERE reviewer = 'reviewer_7';

CREATE INDEX ix_reviews_reviewer ON reviews (reviewer);
ANALYZE reviews;
EXPLAIN (ANALYZE, BUFFERS) SELECT count(*), avg(score) FROM reviews WHERE reviewer = 'reviewer_7';

-- 3. Full aggregate over all reviewers (what /reviewers/stats does): the index does not change the plan much.
EXPLAIN (ANALYZE, BUFFERS)
SELECT reviewer, count(*), avg(score), rank() OVER (ORDER BY avg(score) DESC)
FROM reviews GROUP BY reviewer;
