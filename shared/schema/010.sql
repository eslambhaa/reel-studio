-- Where the older post is: a video on the user's YouTube channel can have a word too.
ALTER TABLE old_posts ADD COLUMN platform TEXT NOT NULL DEFAULT 'instagram';
