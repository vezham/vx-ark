import { createHash, randomBytes, timingSafeEqual } from 'node:crypto'

const entities = {
  '&': '&amp;',
  '<': '&lt;',
  '>': '&gt;',
  '"': '&quot;',
  "'": '&#39;'
}
const escapeHTML = value => value.replace(/[&<>"']/g, ch => entities[ch])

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

export function collectionHandler(store, secret) {
  if (!secret || Buffer.byteLength(secret) < 32)
    throw new Error(
      'Set ARK_COLLECTIONS_PUBLISHER_KEY to a random key of at least 32 bytes'
    )
  const digest = text => createHash('sha256').update(text).digest()
  const publisher = digest(secret)
  return async function handle(req) {
    const path = new URL(req.url).pathname
    function send(status, body = '', type = 'text/plain; charset=utf-8') {
      return new Response(status === 204 ? null : body, {
        status,
        headers: {
          'Content-Type': type,
          'Cache-Control': 'no-store',
          'Referrer-Policy': 'no-referrer',
          'X-Content-Type-Options': 'nosniff',
          'Content-Security-Policy':
            "default-src 'none'; frame-ancestors 'none'; base-uri 'none'; form-action 'none'"
        }
      })
    }
    try {
      const read = /^\/c\/([A-Za-z0-9_-]{32})$/.exec(path)
      if (read && req.method === 'GET') {
        const row = await store.byToken(read[1])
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
          path
        )
      if (!write) return send(404)
      const credential = /^Bearer (.+)$/.exec(
        req.headers.get('authorization') || ''
      )
      if (!credential || !timingSafeEqual(digest(credential[1]), publisher))
        return send(401)
      const id = write[1].toLowerCase()
      if (req.method === 'DELETE') {
        await store.remove(id)
        return send(204)
      }
      if (req.method === 'GET') {
        const entry = await store.byId(id)
        return entry
          ? send(200, JSON.stringify(entry), 'application/json')
          : send(404)
      }
      if (req.method !== 'PUT') return send(405)
      if (req.headers.get('content-type')?.split(';')[0] !== 'application/json')
        return send(415)
      let size = 0
      const chunks = []
      for await (const chunk of req.body ?? []) {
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
      const row = await store.put(
        id,
        randomBytes(24).toString('base64url'),
        payload
      )
      return send(200, JSON.stringify(row), 'application/json')
    } catch {
      return send(500)
    }
  }
}
