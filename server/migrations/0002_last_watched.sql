-- What a room last played, so people can tell their past rooms apart.
ALTER TABLE memberships ADD COLUMN last_title TEXT;
ALTER TABLE memberships ADD COLUMN last_thumbnail TEXT;
