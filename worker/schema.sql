CREATE TABLE teams (
  program TEXT NOT NULL CHECK (program IN ('FRC', 'FTC')),
  team INTEGER NOT NULL CHECK (team BETWEEN 1 AND 99999),
  first_seen TEXT NOT NULL,
  -- Reports received, about one per install. 0 hides the team from the site until it reports again.
  installs INTEGER NOT NULL DEFAULT 1,
  PRIMARY KEY (program, team)
) WITHOUT ROWID;
