CREATE TABLE users (
  id TEXT PRIMARY KEY,
  name TEXT NOT NULL,
  created_at INTEGER NOT NULL,
  terms_at INTEGER NOT NULL,
  suspended INTEGER NOT NULL DEFAULT 0
);
CREATE TABLE room_codes (code TEXT PRIMARY KEY, room_id TEXT NOT NULL);
CREATE INDEX room_codes_room ON room_codes (room_id);
CREATE TABLE memberships (
  user_id TEXT NOT NULL,
  room_id TEXT NOT NULL,
  room_name TEXT NOT NULL,
  last_seen INTEGER NOT NULL,
  PRIMARY KEY (user_id, room_id)
);
CREATE INDEX memberships_room ON memberships (room_id);
CREATE TABLE blocks (
  user_id TEXT NOT NULL,
  blocked_id TEXT NOT NULL,
  created_at INTEGER NOT NULL,
  PRIMARY KEY (user_id, blocked_id)
);
CREATE TABLE reports (
  id TEXT PRIMARY KEY,
  reporter_id TEXT NOT NULL,
  room_id TEXT NOT NULL,
  target_id TEXT NOT NULL,
  message_text TEXT,
  category TEXT NOT NULL,
  detail TEXT NOT NULL,
  created_at INTEGER NOT NULL,
  status TEXT NOT NULL DEFAULT 'open'
);
CREATE INDEX reports_open ON reports (status, created_at);
CREATE TABLE flags (key TEXT PRIMARY KEY, enabled INTEGER NOT NULL);
