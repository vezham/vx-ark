import { execFile } from 'node:child_process'
import { once } from 'node:events'
import { createServer } from 'node:http'
import { json } from 'node:stream/consumers'
import { promisify } from 'node:util'

const runSmoke = async api => {
  const { stdout } = await promisify(execFile)('../../dist/todo-smoke', {
    env: { ...process.env, TODO_TEST_API: api },
    timeout: 60_000
  })
  process.stdout.write(stdout)
}

const createFixture = () => {
  const changes = []
  const rows = new Map()
  return createServer(async (request, response) => {
    const send = (status, body) => {
      response.writeHead(status, { 'Content-Type': 'application/json' })
      response.end(JSON.stringify(body))
    }
    const url = new URL(request.url, 'http://127.0.0.1')
    if (request.method === 'GET' && url.pathname === '/api/changes') {
      const cursor = Number(url.searchParams.get('after'))
      return send(200, {
        items: changes.slice(cursor),
        cursor: changes.length,
        more: false
      })
    }
    if (request.method !== 'POST' || url.pathname !== '/api/mutations') {
      return send(404, {})
    }
    const input = await json(request)
    const current = rows.get(input.resource_id)
    const version = current?.version ?? 0
    if (input.base_version !== version) return send(409, { current })
    const saved = { ...input, version: version + 1 }
    rows.set(saved.resource_id, saved)
    changes.push(saved)
    send(200, saved)
  })
}

if (process.env.TODO_TEST_API) {
  await runSmoke(process.env.TODO_TEST_API)
} else {
  const server = createFixture()
  server.listen(0, '127.0.0.1')
  await once(server, 'listening')
  try {
    await runSmoke(`http://127.0.0.1:${server.address().port}/api/`)
  } finally {
    server.close()
  }
}
