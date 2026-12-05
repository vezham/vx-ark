CREATE TABLE IF NOT EXISTS ark_collections (
  id uuid PRIMARY KEY,
  token text NOT NULL UNIQUE,
  payload text NOT NULL
);
