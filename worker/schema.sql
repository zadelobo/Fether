CREATE TABLE teams (
  program TEXT NOT NULL CHECK (program IN ('FRC', 'FTC')),
  team INTEGER NOT NULL CHECK (team BETWEEN 1 AND 99999),
  first_seen TEXT NOT NULL,
  PRIMARY KEY (program, team)
) WITHOUT ROWID;
