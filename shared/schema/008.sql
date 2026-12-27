-- A post of pictures: their paths in order, as JSON. Empty: it is a video. An app that does not know this must not open
-- the file: it would take the post for a reel without its video.
ALTER TABLE reels ADD COLUMN slides TEXT;
