-- What a whole account gained on a day, from what the platform itself keeps of the time before the app.
CREATE TABLE past_days (
  platform TEXT NOT NULL,
  day TEXT NOT NULL,
  views INTEGER,
  followers INTEGER,
  PRIMARY KEY (platform, day)
) STRICT;
