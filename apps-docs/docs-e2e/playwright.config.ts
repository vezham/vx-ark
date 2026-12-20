import { defineConfig } from '@vezham/config/playwright'

export default defineConfig(__filename, {
  webServer: {
    command: 'pnpm exec nx run docs:preview',
    env: {
      HOST_NAME: 'localhost',
      PRE_PORT: process.env.PRE_PORT || '8080'
    },
    gracefulShutdown: { signal: 'SIGTERM', timeout: 5000 }
  }
})
