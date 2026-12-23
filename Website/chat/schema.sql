-- `name` stays empty: the chat no longer asks for one (#980).
CREATE TABLE IF NOT EXISTS messages (
  id TEXT PRIMARY KEY, at INTEGER NOT NULL, name TEXT NOT NULL, text TEXT NOT NULL,
  lang TEXT NOT NULL, email TEXT, issue INTEGER, emailed INTEGER NOT NULL DEFAULT 0
);
-- Who sent how many, by a hash that changes every day. Rows go after a day.
CREATE TABLE IF NOT EXISTS sent (who TEXT NOT NULL, at INTEGER NOT NULL);
CREATE INDEX IF NOT EXISTS sent_who ON sent (who, at);
