-- Replies to comments. Turning them off for a reel is not an edit of the reel, so it does not cancel its approval.
ALTER TABLE reels ADD COLUMN replies_on INTEGER NOT NULL DEFAULT 1;

-- Posts that were on the account before the app, with a word and a link of their own.
CREATE TABLE old_posts (
  id TEXT PRIMARY KEY NOT NULL,
  media_id TEXT NOT NULL,
  title TEXT NOT NULL,
  keyword TEXT NOT NULL,
  link TEXT NOT NULL,
  followers_only INTEGER NOT NULL,
  is_on INTEGER NOT NULL,
  created_at TEXT NOT NULL
) STRICT;

-- What the service did, copied from it. The numbers are the service's own.
CREATE TABLE reply_log (
  id INTEGER PRIMARY KEY NOT NULL,
  rule_id TEXT NOT NULL,
  username TEXT NOT NULL,
  comment TEXT NOT NULL,
  result TEXT NOT NULL,
  at TEXT NOT NULL
) STRICT;

-- Never keys: those are in the Mac's Keychain.
CREATE TABLE settings (key TEXT PRIMARY KEY NOT NULL, value TEXT NOT NULL) STRICT;
