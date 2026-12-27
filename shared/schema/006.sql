-- How far a video is on its way to YouTube, as JSON. Asking YouTube about the same upload is what keeps it from being
-- there twice.
CREATE TABLE youtube_uploads (post_id TEXT PRIMARY KEY NOT NULL REFERENCES posts(id) ON DELETE CASCADE, value TEXT NOT NULL) STRICT;
