-- What a reel can do besides going out, each only when the user turned it on. The file for any comment, and not only for the
-- word; a first comment of our own; and the same video as a story. An app that does not know these must not open the file:
-- it would send a reel out without them.
ALTER TABLE reels ADD COLUMN answers_all INTEGER NOT NULL DEFAULT 0;
ALTER TABLE reels ADD COLUMN first_comment TEXT;
ALTER TABLE reels ADD COLUMN shares_story INTEGER NOT NULL DEFAULT 0;
ALTER TABLE old_posts ADD COLUMN answers_all INTEGER NOT NULL DEFAULT 0;

-- Whom YouTube comments were answered: only a fingerprint of the person and the video together, so nobody gets it twice.
CREATE TABLE youtube_replies (person TEXT PRIMARY KEY NOT NULL, at TEXT NOT NULL) STRICT;
