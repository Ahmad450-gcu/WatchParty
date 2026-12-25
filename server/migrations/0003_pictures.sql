-- Profile pictures. Small, so the database can hold them.
CREATE TABLE pictures (id TEXT PRIMARY KEY, user_id TEXT NOT NULL, bytes BLOB NOT NULL, created_at INTEGER NOT NULL);
CREATE INDEX pictures_user ON pictures (user_id);
ALTER TABLE users ADD COLUMN picture TEXT;
-- The picture someone had when they were reported, kept until the report is resolved.
ALTER TABLE reports ADD COLUMN picture TEXT;
