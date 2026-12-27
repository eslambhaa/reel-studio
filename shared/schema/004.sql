-- Publishing. An app that does not know these must not open the file: it would mark a post as missed that the service is
-- about to publish.
-- When the order was first sent to the service. The answer may be lost, so from here on only the service says what
-- happened.
ALTER TABLE posts ADD COLUMN sent_at TEXT;
-- When the service said it has it.
ALTER TABLE posts ADD COLUMN delivered_at TEXT;

-- How far a reel's files are on their way to the customer's service, as JSON.
CREATE TABLE uploads (reel_id TEXT PRIMARY KEY NOT NULL REFERENCES reels(id) ON DELETE CASCADE, value TEXT NOT NULL) STRICT;
