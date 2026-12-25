-- 002_job_steps.sql: Per-step status tracking for parallel AI pipeline and selective retry

ALTER TABLE ai_jobs ADD COLUMN steps_json TEXT NOT NULL DEFAULT '{}';
