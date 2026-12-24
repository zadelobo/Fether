-- Run once on the database that schema.sql created before it had "installs".
ALTER TABLE teams ADD COLUMN installs INTEGER NOT NULL DEFAULT 1;
-- Test entries from development. They stay hidden on the site until a real install reports them.
UPDATE teams SET installs = 0 WHERE program = 'FRC' AND team IN (254, 1234, 1678, 3939);
