-- How far a video is on its way to YouTube, as JSON. Asking YouTube about the same upload is what keeps it from being
-- there twice.
CREATE TABLE youtube_uploads (post_id TEXT PRIMARY KEY NOT NULL REFERENCES posts(id) ON DELETE CASCADE, value TEXT NOT NULL) STRICT;

-- Whose account a post was approved for, by the platform's own number. Empty: none was connected yet, and then it is for
-- the first one that is.
ALTER TABLE posts ADD COLUMN account TEXT;
