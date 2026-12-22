-- 001_init.sql: DreamSpace SQLite schema (WAL mode, foreign keys enforced)

CREATE TABLE IF NOT EXISTS users (
    id            TEXT PRIMARY KEY,
    email         TEXT NOT NULL COLLATE NOCASE UNIQUE,
    password_hash TEXT NOT NULL,
    display_name  TEXT NOT NULL DEFAULT '',
    locale        TEXT NOT NULL DEFAULT 'ru',
    created_at    TEXT NOT NULL,
    updated_at    TEXT NOT NULL
);

CREATE TABLE IF NOT EXISTS sync_counters (
    user_id TEXT PRIMARY KEY REFERENCES users(id) ON DELETE CASCADE,
    version INTEGER NOT NULL DEFAULT 0
);

CREATE TABLE IF NOT EXISTS refresh_tokens (
    id          TEXT PRIMARY KEY,
    user_id     TEXT NOT NULL REFERENCES users(id) ON DELETE CASCADE,
    token_hash  TEXT NOT NULL UNIQUE,
    family_id   TEXT NOT NULL,
    device_name TEXT NOT NULL DEFAULT '',
    expires_at  TEXT NOT NULL,
    revoked_at  TEXT,
    created_at  TEXT NOT NULL
);
CREATE INDEX IF NOT EXISTS idx_refresh_tokens_user ON refresh_tokens(user_id);
CREATE INDEX IF NOT EXISTS idx_refresh_tokens_family ON refresh_tokens(family_id);

CREATE TABLE IF NOT EXISTS dreams (
    user_id                 TEXT NOT NULL REFERENCES users(id) ON DELETE CASCADE,
    id                      TEXT NOT NULL,
    title                   TEXT NOT NULL DEFAULT '',
    description             TEXT NOT NULL DEFAULT '',
    dream_date              TEXT NOT NULL,
    mood                    TEXT,
    type                    TEXT NOT NULL DEFAULT 'normal',
    theme                   TEXT,
    recurring               INTEGER NOT NULL DEFAULT 0,
    lucidity                INTEGER,
    vividness               INTEGER,
    favorite                INTEGER NOT NULL DEFAULT 0,
    artwork                 TEXT NOT NULL DEFAULT 'moon_library',
    demo                    INTEGER NOT NULL DEFAULT 0,
    source                  TEXT NOT NULL DEFAULT 'typed',
    status                  TEXT,
    bedtime_tags_json       TEXT NOT NULL DEFAULT '[]',
    ai_suggested            INTEGER NOT NULL DEFAULT 0,
    user_edited_fields_json TEXT NOT NULL DEFAULT '[]',
    interpretation_json     TEXT,
    analysis_hash           TEXT,
    created_at              TEXT NOT NULL,
    updated_at              TEXT NOT NULL,
    deleted_at              TEXT,
    sync_version            INTEGER NOT NULL DEFAULT 0,
    PRIMARY KEY (user_id, id)
);
CREATE INDEX IF NOT EXISTS idx_dreams_user_sync ON dreams(user_id, sync_version);
CREATE INDEX IF NOT EXISTS idx_dreams_user_date ON dreams(user_id, dream_date);

CREATE TABLE IF NOT EXISTS elements (
    user_id      TEXT NOT NULL REFERENCES users(id) ON DELETE CASCADE,
    id           TEXT NOT NULL,
    name         TEXT NOT NULL,
    normalized   TEXT NOT NULL,
    kind         TEXT NOT NULL,
    updated_at   TEXT NOT NULL,
    deleted_at   TEXT,
    sync_version INTEGER NOT NULL DEFAULT 0,
    PRIMARY KEY (user_id, id)
);
CREATE INDEX IF NOT EXISTS idx_elements_user_sync ON elements(user_id, sync_version);
CREATE INDEX IF NOT EXISTS idx_elements_lookup ON elements(user_id, normalized, kind);

CREATE TABLE IF NOT EXISTS dream_links (
    user_id    TEXT NOT NULL REFERENCES users(id) ON DELETE CASCADE,
    dream_id   TEXT NOT NULL,
    element_id TEXT NOT NULL,
    PRIMARY KEY (user_id, dream_id, element_id),
    FOREIGN KEY (user_id, dream_id) REFERENCES dreams(user_id, id) ON DELETE CASCADE,
    FOREIGN KEY (user_id, element_id) REFERENCES elements(user_id, id) ON DELETE CASCADE
);

CREATE TABLE IF NOT EXISTS characters (
    user_id      TEXT NOT NULL REFERENCES users(id) ON DELETE CASCADE,
    id           TEXT NOT NULL,
    name         TEXT NOT NULL,
    relation     TEXT,
    notes        TEXT,
    created_at   TEXT NOT NULL,
    updated_at   TEXT NOT NULL,
    deleted_at   TEXT,
    sync_version INTEGER NOT NULL DEFAULT 0,
    PRIMARY KEY (user_id, id)
);
CREATE INDEX IF NOT EXISTS idx_characters_user_sync ON characters(user_id, sync_version);

CREATE TABLE IF NOT EXISTS character_matches (
    user_id        TEXT NOT NULL REFERENCES users(id) ON DELETE CASCADE,
    dream_id       TEXT NOT NULL,
    candidate_id   TEXT NOT NULL,
    candidate_name TEXT NOT NULL,
    mention        TEXT,
    role_in_dream  TEXT,
    reason         TEXT,
    confidence     REAL NOT NULL DEFAULT 1.0,
    resolved       INTEGER,
    updated_at     TEXT NOT NULL,
    sync_version   INTEGER NOT NULL DEFAULT 0,
    PRIMARY KEY (user_id, dream_id, candidate_id)
);
CREATE INDEX IF NOT EXISTS idx_matches_user_sync ON character_matches(user_id, sync_version);

CREATE TABLE IF NOT EXISTS user_preferences (
    user_id      TEXT NOT NULL REFERENCES users(id) ON DELETE CASCADE,
    pref_key     TEXT NOT NULL,
    pref_value   TEXT NOT NULL,
    updated_at   TEXT NOT NULL,
    sync_version INTEGER NOT NULL DEFAULT 0,
    PRIMARY KEY (user_id, pref_key)
);

CREATE TABLE IF NOT EXISTS ai_jobs (
    id           TEXT PRIMARY KEY,
    user_id      TEXT NOT NULL REFERENCES users(id) ON DELETE CASCADE,
    dream_id     TEXT NOT NULL,
    kind         TEXT NOT NULL, -- "audio_full" or "text_full"
    stage        TEXT NOT NULL DEFAULT 'transcribe',
    progress     REAL NOT NULL DEFAULT 0.0,
    status       TEXT NOT NULL DEFAULT 'queued', -- queued, running, done, failed
    audio_path   TEXT,
    audio_mime   TEXT,
    locale       TEXT NOT NULL DEFAULT 'ru',
    attempts     INTEGER NOT NULL DEFAULT 0,
    max_attempts INTEGER NOT NULL DEFAULT 3,
    last_error   TEXT,
    result_json  TEXT,
    created_at   TEXT NOT NULL,
    updated_at   TEXT NOT NULL
);
CREATE INDEX IF NOT EXISTS idx_ai_jobs_status ON ai_jobs(status, updated_at);
CREATE INDEX IF NOT EXISTS idx_ai_jobs_user_dream ON ai_jobs(user_id, dream_id);

CREATE TABLE IF NOT EXISTS covers (
    id           TEXT PRIMARY KEY,
    user_id      TEXT NOT NULL REFERENCES users(id) ON DELETE CASCADE,
    dream_id     TEXT NOT NULL,
    file_path    TEXT NOT NULL,
    thumb_path   TEXT NOT NULL,
    content_type TEXT NOT NULL DEFAULT 'image/jpeg',
    prompt_used  TEXT NOT NULL DEFAULT '',
    etag         TEXT NOT NULL,
    size_bytes   INTEGER NOT NULL DEFAULT 0,
    created_at   TEXT NOT NULL
);
CREATE INDEX IF NOT EXISTS idx_covers_user_dream ON covers(user_id, dream_id);

CREATE TABLE IF NOT EXISTS idempotency_keys (
    user_id       TEXT NOT NULL REFERENCES users(id) ON DELETE CASCADE,
    idem_key      TEXT NOT NULL,
    endpoint      TEXT NOT NULL,
    status_code   INTEGER NOT NULL,
    response_body TEXT NOT NULL,
    created_at    TEXT NOT NULL,
    PRIMARY KEY (user_id, idem_key)
);
