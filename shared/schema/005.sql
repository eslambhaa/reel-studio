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
