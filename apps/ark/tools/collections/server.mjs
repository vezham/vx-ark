import { createHash, randomBytes, timingSafeEqual } from 'node:crypto'
import { createServer } from 'node:http'
import { DatabaseSync } from 'node:sqlite'

const entities = {
  '&': '&amp;',
  '<': '&lt;',
  '>': '&gt;',
  '"': '&quot;',
  "'": '&#39;'
}
const escapeHTML = value => value.replace(/[&<>"']/g, ch => entities[ch])

// One publisher per installation. Readers receive only the random link for one collection.
const secret = process.env.ARK_COLLECTIONS_PUBLISHER_KEY
if (!secret || Buffer.byteLength(secret) < 32)
  throw new Error(
    'Set ARK_COLLECTIONS_PUBLISHER_KEY to a random key of at least 32 bytes'
  )
const digest = text => createHash('sha256').update(text).digest()
const publisher = digest(secret)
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
const limit = 2 * 1024 * 1024
function validate(input) {
  if (
    !input ||
    typeof input.name !== 'string' ||
    !Array.isArray(input.links) ||
    input.links.length < 1 ||
    input.links.length > 5000
  )
    throw Error()
  return {
    name: input.name,
    links: input.links.map(({ title, url }) => {
      if (typeof title !== 'string' || typeof url !== 'string') throw Error()
      const link = new URL(url)
      if (
        !['http:', 'https:'].includes(link.protocol) ||
        !link.hostname ||
        link.username ||
        link.password
      )
        throw Error()
      return { title, url: link.href }
    })
  }
}
const server = createServer(async (req, res) => {
  res.setHeader('Cache-Control', 'no-store')
  res.setHeader('Referrer-Policy', 'no-referrer')
  res.setHeader('X-Content-Type-Options', 'nosniff')
  res.setHeader(
    'Content-Security-Policy',
    "default-src 'none'; frame-ancestors 'none'; base-uri 'none'; form-action 'none'"
  )
  const send = (status, text = '', type = 'text/plain; charset=utf-8') => {
    res.writeHead(status, { 'Content-Type': type })
    res.end(text)
  }
  try {
    const read = /^\/c\/([A-Za-z0-9_-]{32})$/.exec(req.url)
    if (read && req.method === 'GET') {
      const row = byToken.get(read[1])
      if (!row) return send(404)
      const { name, links } = JSON.parse(row.payload)
      return send(
        200,
        '<!doctype html><html lang="en"><meta charset="utf-8"><meta name="viewport" content="width=device-width,initial-scale=1"><title>' +
          escapeHTML(name) +
          '</title><main><h1>' +
          escapeHTML(name) +
          '</h1><ol>' +
          links
            .map(
              l =>
                '<li><a href="' +
                escapeHTML(l.url) +
                '">' +
                escapeHTML(l.title || l.url) +
                '</a></li>'
            )
            .join('') +
          '</ol></main></html>',
        'text/html; charset=utf-8'
      )
    }
    const write =
      /^\/v1\/collections\/([0-9a-f]{8}-(?:[0-9a-f]{4}-){3}[0-9a-f]{12})$/i.exec(
        req.url
      )
    if (!write) return send(404)
    const credential = /^Bearer (.+)$/.exec(req.headers.authorization || '')
    if (!credential || !timingSafeEqual(digest(credential[1]), publisher))
      return send(401)
    const id = write[1].toLowerCase()
    if (req.method === 'DELETE') {
      remove.run(id)
      return send(204)
    }
    if (req.method === 'GET') {
      const entry = byId.get(id)
      return entry
        ? send(200, JSON.stringify(entry), 'application/json')
        : send(404)
    }
    if (req.method !== 'PUT') return send(405)
    if (req.headers['content-type']?.split(';')[0] !== 'application/json')
      return send(415)
    let size = 0
    const chunks = []
    for await (const chunk of req) {
      size += chunk.length
      if (size > limit) return send(413)
      chunks.push(chunk)
    }
    let payload
    try {
      payload = JSON.stringify(
        validate(JSON.parse(Buffer.concat(chunks).toString()))
      )
    } catch {
      return send(400)
    }
    const row = put.get(id, randomBytes(24).toString('base64url'), payload)
    send(200, JSON.stringify(row), 'application/json')
  } catch {
    if (!res.headersSent) send(500)
    else res.destroy()
  }
})
server.requestTimeout = 30000
server.listen(Number(process.env.PORT || 8787), '127.0.0.1')
