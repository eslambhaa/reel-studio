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
