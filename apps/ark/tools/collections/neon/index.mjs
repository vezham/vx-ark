import { neon } from '@neondatabase/serverless'

import { collectionHandler } from '../handler.mjs'

const sql = neon(process.env.DATABASE_URL)
export default collectionHandler(
  {
    async byToken(token) {
      const [row] =
        await sql`SELECT payload FROM ark_collections WHERE token = ${token}`
      return row
    },
    async byId(id) {
      const [row] =
        await sql`SELECT token FROM ark_collections WHERE id = ${id}`
      return row
    },
    async put(id, token, payload) {
      const [row] = await sql`INSERT INTO ark_collections (id, token, payload)
      VALUES (${id}, ${token}, ${payload})
      ON CONFLICT (id) DO UPDATE SET payload = EXCLUDED.payload RETURNING token`
      return row
    },
    async remove(id) {
      await sql`DELETE FROM ark_collections WHERE id = ${id}`
    }
  },
  process.env.ARK_COLLECTIONS_PUBLISHER_KEY
)
