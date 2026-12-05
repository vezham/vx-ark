import { createServer } from 'node:http'
import { DatabaseSync } from 'node:sqlite'

import { collectionHandler } from './handler.mjs'

process.umask(0o077)
const db = new DatabaseSync(
  process.env.ARK_COLLECTIONS_DB || 'ark-collections.sqlite'
)
db.exec(
  'CREATE TABLE IF NOT EXISTS collections (id TEXT PRIMARY KEY, token TEXT NOT NULL UNIQUE, payload TEXT NOT NULL)'
)
const byToken = db.prepare('SELECT payload FROM collections WHERE token = ?')
const byId = db.prepare('SELECT token FROM collections WHERE id = ?')
const put = db.prepare(
  'INSERT INTO collections VALUES (?, ?, ?) ON CONFLICT(id) DO UPDATE SET payload = excluded.payload RETURNING token'
)
const remove = db.prepare('DELETE FROM collections WHERE id = ?')
const handle = collectionHandler(
  {
    byToken: token => byToken.get(token),
    byId: id => byId.get(id),
    put: (id, token, payload) => put.get(id, token, payload),
    remove: id => remove.run(id)
  },
  process.env.ARK_COLLECTIONS_PUBLISHER_KEY
)
const server = createServer(async (req, res) => {
  try {
    const request = new Request(new URL(req.url, 'http://localhost'), {
      method: req.method,
      headers: req.headers,
      ...(req.method === 'GET' || req.method === 'HEAD'
        ? {}
        : { body: req, duplex: 'half' })
    })
    const response = await handle(request)
    res.writeHead(response.status, Object.fromEntries(response.headers))
    res.end(Buffer.from(await response.arrayBuffer()))
  } catch {
    res.writeHead(400)
    res.end()
  }
})
server.requestTimeout = 30000
server.listen(Number(process.env.PORT || 8787), '127.0.0.1')
