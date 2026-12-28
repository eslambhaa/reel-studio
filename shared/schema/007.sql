-- Another caption for one platform, as JSON by platform. Empty: the same caption everywhere.
ALTER TABLE reels ADD COLUMN captions TEXT;

-- Reels that are only an idea. `day` is the user's own day: "2026-12-27".
CREATE TABLE ideas (
  id TEXT PRIMARY KEY NOT NULL,
  title TEXT NOT NULL,
  day TEXT,
  done INTEGER NOT NULL DEFAULT 0,
  created_at TEXT NOT NULL
) STRICT;
