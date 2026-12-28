import react from '@vitejs/plugin-react'
import type { Plugin } from 'vite'
import { defineConfig } from 'vitest/config'
import { startBridge } from './dev/bridge.ts'

export default defineConfig({
  plugins: [react(), onAComputer()],
  build: { target: 'safari17', outDir: '../build/web', emptyOutDir: true },
  server: { fs: { allow: ['..'] } },
  test: { environment: 'node' },
})

/** `npm run dev`: the app's database code answers from the files in FORT_MOX_DB="<bridge> <catalog.db> <mine.db> <sql folder>". */
function onAComputer(): Plugin {
  return {
    name: 'fort-mox-on-a-computer',
    apply: 'serve',
    configureServer(server) {
      const [program, ...files] = process.env.FORT_MOX_DB?.split(' ') ?? []
      if (!program) return
      const bridge = startBridge(program, files)
      server.httpServer?.once('close', () => bridge.stop())
      server.middlewares.use('/db', (req, res) => {
        const parts: Buffer[] = []
        req.on('data', (part: Buffer) => parts.push(part))
        req.on('end', () => {
          const ask = req.url === '/change' ? bridge.change : bridge.query
          ask(Buffer.concat(parts).toString()).then((text) => res.end(text), (e: Error) => { res.statusCode = 500; res.end(e.message) })
        })
      })
      server.middlewares.use('/image', (req, res) => {
        const url = new URL(req.url!, 'http://localhost').searchParams.get('url')!
        fetch(url, { headers: { 'User-Agent': 'FortMox/dev', Accept: '*/*' } }).then(async (r) => { res.setHeader('Content-Type', r.headers.get('content-type')!); res.end(Buffer.from(await r.arrayBuffer())) },
          () => { res.statusCode = 502; res.end() })
      })
    },
  }
}
