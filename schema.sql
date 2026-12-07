-- Instagram comment → private reply DM (n8n)
-- Run once: psql -U <user> -d <db> -f schema.sql
-- PostgreSQL 13+

BEGIN;

CREATE SCHEMA IF NOT EXISTS ig;
SET LOCAL search_path = ig;

-- App-level secrets (single row). Keeps secrets out of env/compose.
CREATE TABLE IF NOT EXISTS ig_app_config (
  id            int PRIMARY KEY DEFAULT 1 CHECK (id = 1),
  app_secret    text NOT NULL,                    -- Meta App → Settings → Basic → App Secret
  verify_token  text NOT NULL CHECK (length(verify_token) >= 16),
  updated_at    timestamptz NOT NULL DEFAULT now()
);

-- Long-lived Instagram-Login token per professional account
CREATE TABLE IF NOT EXISTS ig_account_token (
  ig_user_id    text PRIMARY KEY,                 -- = webhook entry.id (Instagram professional account ID)
  username      text,
  access_token  text        NOT NULL,
  expires_at    timestamptz,
  refreshed_at  timestamptz NOT NULL DEFAULT now(),
  created_at    timestamptz NOT NULL DEFAULT now()
);

-- One row per handled comment (dedupe + audit log)
CREATE TABLE IF NOT EXISTS ig_comment_dm (
  comment_id          text PRIMARY KEY,           -- Meta retries webhooks up to 36h → idempotency key
  ig_user_id          text        NOT NULL,
  media_id            text,
  commenter_id        text        NOT NULL,
  commenter_username  text,
  rule                text        NOT NULL,
  keyword             text        NOT NULL,
  comment_text        text,
  status              text        NOT NULL DEFAULT 'pending'
                       CHECK (status IN ('pending', 'sent', 'failed')),
  message_id          text,
  error               text,
  created_at          timestamptz NOT NULL DEFAULT now(),
  sent_at             timestamptz
);

-- Same user commenting the same keyword twice on the same reel → one DM only
CREATE UNIQUE INDEX IF NOT EXISTS ig_comment_dm_once_per_user_media_rule
  ON ig_comment_dm (media_id, commenter_id, rule);

CREATE INDEX IF NOT EXISTS ig_comment_dm_created_at ON ig_comment_dm (created_at DESC);
CREATE INDEX IF NOT EXISTS ig_comment_dm_status     ON ig_comment_dm (status) WHERE status <> 'sent';

COMMIT;

-- ---------------------------------------------------------------------------
-- Least-privilege role for n8n (optional, recommended)
-- CREATE ROLE n8n_ig LOGIN PASSWORD '<STRONG_PASSWORD>';
-- GRANT USAGE ON SCHEMA ig TO n8n_ig;
-- GRANT SELECT, INSERT, UPDATE ON ig.ig_comment_dm TO n8n_ig;
-- GRANT SELECT, UPDATE ON ig.ig_account_token TO n8n_ig;
-- GRANT SELECT ON ig.ig_app_config TO n8n_ig;

-- ---------------------------------------------------------------------------
-- App secrets (once):
-- INSERT INTO ig.ig_app_config (id, app_secret, verify_token) VALUES (1, '<APP_SECRET>', '<VERIFY_TOKEN_16+_CHARS>')
-- ON CONFLICT (id) DO UPDATE SET app_secret = EXCLUDED.app_secret, verify_token = EXCLUDED.verify_token, updated_at = now();

-- Bootstrap the token once (values from Meta App Dashboard → Generate token)
-- INSERT INTO ig.ig_account_token (ig_user_id, username, access_token, expires_at)
-- VALUES ('<IG_USER_ID>', '<IG_USERNAME>', '<LONG_LIVED_TOKEN>', now() + interval '60 days')
-- ON CONFLICT (ig_user_id) DO UPDATE
--   SET access_token = EXCLUDED.access_token,
--       expires_at   = EXCLUDED.expires_at,
--       refreshed_at = now();

-- ---------------------------------------------------------------------------
-- Useful queries
-- Per-reel / per-keyword stats:
-- SELECT media_id, rule, count(*) FILTER (WHERE status='sent') AS sent,
--        count(*) FILTER (WHERE status='failed') AS failed
-- FROM ig.ig_comment_dm GROUP BY 1,2 ORDER BY sent DESC;
--
-- Failures still inside the 7-day private-reply window (re-send manually or via a retry workflow):
-- SELECT comment_id, commenter_username, error FROM ig.ig_comment_dm
-- WHERE status = 'failed' AND created_at > now() - interval '6 days';
