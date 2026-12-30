enum Schema {
  /// Each entry upgrades the file by one version. Shipped entries never change.
  /// Kept identical to shared/schema, which the Windows app uses too.
  static let migrations = [
    #"""
    CREATE TABLE reels (
      id TEXT PRIMARY KEY NOT NULL,
      title TEXT NOT NULL,
      video_path TEXT NOT NULL,
      cover_path TEXT,
      caption TEXT NOT NULL,
      reply_keyword TEXT,
      reply_link TEXT,
      followers_only INTEGER NOT NULL,
      created_at TEXT NOT NULL
    ) STRICT;

    CREATE TABLE posts (
      id TEXT PRIMARY KEY NOT NULL,
      reel_id TEXT NOT NULL REFERENCES reels(id) ON DELETE CASCADE,
      platform TEXT NOT NULL,
      status TEXT NOT NULL,
      scheduled_at TEXT,
      approved_at TEXT,
      published_at TEXT,
      external_id TEXT,
      external_url TEXT,
      last_error TEXT,
      UNIQUE (reel_id, platform)
    ) STRICT;

    """#,
    #"""
    -- Posts can now be for youtube and tiktok. The tables are the same, but an app that does not know these platforms
    -- must refuse the file instead of hiding those posts.

    """#,
    #"""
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

    """#,
    #"""
    -- Publishing. An app that does not know these must not open the file: it would mark a post as missed that the service is
    -- about to publish.
    -- When the order was first sent to the service. The answer may be lost, so from here on only the service says what
    -- happened.
    ALTER TABLE posts ADD COLUMN sent_at TEXT;
    -- When the service said it has it.
    ALTER TABLE posts ADD COLUMN delivered_at TEXT;

    -- The number of the approval an order is for. It only goes up, even when the Mac's clock goes back.
    ALTER TABLE posts ADD COLUMN attempt INTEGER NOT NULL DEFAULT 0;
    UPDATE posts SET attempt = 1 WHERE status = 'scheduled';

    -- How far a reel's files are on their way to the customer's service, as JSON.
    CREATE TABLE uploads (reel_id TEXT PRIMARY KEY NOT NULL REFERENCES reels(id) ON DELETE CASCADE, value TEXT NOT NULL) STRICT;

    """#,
    #"""
    -- What the platforms said about each post, day by day, copied from the service. An empty number was not given.
    CREATE TABLE account_media (
      id TEXT PRIMARY KEY NOT NULL,
      platform TEXT NOT NULL,
      caption TEXT NOT NULL,
      permalink TEXT NOT NULL,
      at TEXT NOT NULL
    ) STRICT;

    CREATE TABLE media_numbers (
      day TEXT NOT NULL,
      media TEXT NOT NULL,
      views INTEGER,
      reach INTEGER,
      saves INTEGER,
      shares INTEGER,
      likes INTEGER,
      comments INTEGER,
      PRIMARY KEY (day, media)
    ) STRICT;

    CREATE TABLE account_days (day TEXT PRIMARY KEY NOT NULL, followers INTEGER) STRICT;

    """#,
    #"""
    -- How far a video is on its way to YouTube, as JSON. Asking YouTube about the same upload is what keeps it from being
    -- there twice.
    CREATE TABLE youtube_uploads (post_id TEXT PRIMARY KEY NOT NULL REFERENCES posts(id) ON DELETE CASCADE, value TEXT NOT NULL) STRICT;

    -- Whose account a post was approved for, by the platform's own number. Empty: none was connected yet, and then it is for
    -- the first one that is.
    ALTER TABLE posts ADD COLUMN account TEXT;

    """#,
    #"""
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

    """#,
    #"""
    -- A post of pictures: their paths in order, as JSON. Empty: it is a video. An app that does not know this must not open
    -- the file: it would take the post for a reel without its video.
    ALTER TABLE reels ADD COLUMN slides TEXT;

    """#,
    #"""
    -- What a reel can do besides going out, each only when the user turned it on. The file for any comment, and not only for the
    -- word; and a first comment of our own. An app that does not know these must not open the file:
    -- it would send a reel out without them.
    ALTER TABLE reels ADD COLUMN answers_all INTEGER NOT NULL DEFAULT 0;
    ALTER TABLE reels ADD COLUMN first_comment TEXT;
    ALTER TABLE old_posts ADD COLUMN answers_all INTEGER NOT NULL DEFAULT 0;

    """#,
    #"""
    -- Where the older post is: a video on the user's YouTube channel can have a word too.
    ALTER TABLE old_posts ADD COLUMN platform TEXT NOT NULL DEFAULT 'instagram';

    """#,
    #"""
    -- Followers of every platform, day by day. `views`: of the whole channel since it began, where the platform says so.
    CREATE TABLE follower_days (
      platform TEXT NOT NULL,
      day TEXT NOT NULL,
      followers INTEGER,
      views INTEGER,
      PRIMARY KEY (platform, day)
    ) STRICT;
    INSERT INTO follower_days (platform, day, followers) SELECT 'instagram', day, followers FROM account_days;
    DROP TABLE account_days;

    """#,
    #"""
    -- What a whole account gained on a day, from what the platform itself keeps of the time before the app.
    CREATE TABLE past_days (
      platform TEXT NOT NULL,
      day TEXT NOT NULL,
      views INTEGER,
      followers INTEGER,
      PRIMARY KEY (platform, day)
    ) STRICT;

    """#,
    #"""
    -- `answers_all` can be 2: a word like the reel's. Nothing changes in the file, and still an app that does not know this must
    -- not open it: it would take the 2 for any comment, and answer everybody.

    """#,
  ]
}
