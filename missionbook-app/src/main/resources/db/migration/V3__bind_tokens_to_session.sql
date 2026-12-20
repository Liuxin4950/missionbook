ALTER TABLE refresh_tokens ADD COLUMN session_id UUID NOT NULL DEFAULT gen_random_uuid();

CREATE INDEX idx_refresh_tokens_active_session ON refresh_tokens (session_id) WHERE revoked_at IS NULL;
