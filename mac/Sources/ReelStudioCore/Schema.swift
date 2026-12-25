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
  ]
}
