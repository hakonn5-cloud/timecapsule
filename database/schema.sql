-- TimeCapsule database schema (PostgreSQL 16).
-- Safe to run many times: it only creates what is missing.

CREATE TABLE IF NOT EXISTS users (
    id            SERIAL PRIMARY KEY,
    email         VARCHAR(255) NOT NULL UNIQUE,
    password_hash VARCHAR(255) NOT NULL,
    created_at    TIMESTAMP NOT NULL DEFAULT (NOW() AT TIME ZONE 'UTC')
);

CREATE TABLE IF NOT EXISTS capsules (
    id              SERIAL PRIMARY KEY,
    user_id         INTEGER NOT NULL REFERENCES users(id) ON DELETE CASCADE,
    title           VARCHAR(120) NOT NULL,
    message         TEXT NOT NULL,
    open_at         TIMESTAMP NOT NULL,
    is_public       BOOLEAN NOT NULL DEFAULT FALSE,
    recipient_email VARCHAR(255),
    file_path       VARCHAR(255),
    file_name       VARCHAR(255),
    file_mime       VARCHAR(100),
    opened_at       TIMESTAMP,
    created_at      TIMESTAMP NOT NULL DEFAULT (NOW() AT TIME ZONE 'UTC')
);

CREATE INDEX IF NOT EXISTS capsules_user_id_idx ON capsules (user_id);
CREATE INDEX IF NOT EXISTS capsules_open_at_idx ON capsules (open_at);

CREATE TABLE IF NOT EXISTS notifications (
    id         SERIAL PRIMARY KEY,
    capsule_id INTEGER NOT NULL REFERENCES capsules(id) ON DELETE CASCADE,
    user_id    INTEGER NOT NULL REFERENCES users(id) ON DELETE CASCADE,
    recipient  VARCHAR(255) NOT NULL,
    message    TEXT NOT NULL,
    created_at TIMESTAMP NOT NULL DEFAULT (NOW() AT TIME ZONE 'UTC')
);

CREATE INDEX IF NOT EXISTS notifications_user_id_idx ON notifications (user_id);

-- Lab 7: notifications are written by Lambda functions from events. SQS delivers a
-- message at least once, so each row keeps the id of its event and a repeated event
-- cannot create a second row (INSERT ... ON CONFLICT (event_id) DO NOTHING).
ALTER TABLE notifications ADD COLUMN IF NOT EXISTS event_id VARCHAR(64);
CREATE UNIQUE INDEX IF NOT EXISTS notifications_event_id_key ON notifications (event_id);

-- Individual work: the mailer Lambda sends real e-mails through Amazon SES and keeps
-- the SES message id. NULL means the e-mail has not been sent (yet).
ALTER TABLE notifications ADD COLUMN IF NOT EXISTS email_message_id VARCHAR(100);
ALTER TABLE notifications ADD COLUMN IF NOT EXISTS email_sent_at TIMESTAMP;

-- Built-in "Guest" user, used when AUTH_ENABLED=false.
-- The password hash is not a valid bcrypt hash, so nobody can log in as guest.
INSERT INTO users (id, email, password_hash)
VALUES (1, 'guest@timecapsule.local', '!')
ON CONFLICT (id) DO NOTHING;

-- Make sure new users get ids after the guest user.
SELECT setval('users_id_seq', GREATEST((SELECT MAX(id) FROM users), 1));
