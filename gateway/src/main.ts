import 'reflect-metadata'
import { All, Controller, Module, Req, Res } from '@nestjs/common'
import { NestFactory } from '@nestjs/core'
import express, { Request, Response, NextFunction } from 'express'
import { rateLimit } from 'express-rate-limit'
import { resolve } from 'node:path'

const users = process.env.USERS_URL || 'http://127.0.0.1:8081'
const ledger = process.env.LEDGER_URL || 'http://127.0.0.1:8082'
const read = /^\/api\/(wallet|activity|contacts\/[a-zA-Z0-9_]{3,30}|transfers\/[a-f0-9-]{36})$/
const auth = /^\/api\/auth\/(demo|register|login|logout)$/

@Controller()
class Gateway {
  @All('api/*path')
  async route(@Req() req: Request, @Res() res: Response) {
    res.set('Cache-Control', 'no-store')
    try {
      if (req.path === '/api/health' && req.method === 'GET') {
        const probes = await Promise.all(
          [users + '/api/auth/health', ledger + '/api/health'].map((url) =>
            fetch(url, { signal: AbortSignal.timeout(2500) }),
          ),
        )
        const ready = probes.every((r) => r.ok)
        return res.status(ready ? 200 : 503).json({ ready })
      }
      const isAuth = auth.test(req.path)
      const post = req.method === 'POST'
      if (
        !(post && (isAuth || req.path === '/api/transfers')) &&
        !(req.method === 'GET' && read.test(req.path))
      ) {
        return res.status(404).json({ error: 'NOT_FOUND' })
      }
      if (post && !req.is('application/json'))
        return res.status(415).json({ error: 'JSON_REQUIRED' })
      const origin = req.get('origin')
      if (
        post &&
        origin &&
        !['http://' + req.get('host'), 'https://' + req.get('host')].includes(origin)
      ) {
        return res.status(403).json({ error: 'BAD_ORIGIN' })
      }
      const headers: Record<string, string> = { accept: 'application/json' }
      if (post) headers['content-type'] = 'application/json'
      for (const name of ['cookie', 'idempotency-key', 'x-wallet-handle']) {
        const value = req.get(name)
        if (value) headers[name] = value
      }
      const path = req.path === '/api/activity' ? req.originalUrl : req.path
      const upstream = await fetch((isAuth ? users : ledger) + path, {
        method: req.method,
        headers,
        body: post ? req.body : undefined,
        signal: AbortSignal.timeout(12000),
        redirect: 'error',
      })
      if (upstream.status >= 500) return res.status(503).json({ error: 'UNAVAILABLE' })
      for (const header of ['set-cookie', 'idempotency-replayed']) {
        const value = upstream.headers.get(header)
        if (value) res.set(header, value)
      }
      if (upstream.status === 204) return res.status(204).end()
      const data = (await upstream.json().catch(() => null)) as { error?: string } | null
      return res
        .status(upstream.status)
        .json(
          upstream.ok
            ? data
            : { error: data?.error?.match(/^[A-Z_]+$/) ? data.error : 'INVALID_REQUEST' },
        )
    } catch {
      return res.status(503).json({ error: 'UNAVAILABLE' })
    }
  }
}

@Module({ controllers: [Gateway] })
class AppModule {}

async function main() {
  const app = await NestFactory.create(AppModule, { bodyParser: false })
  const server = app.getHttpAdapter().getInstance() as express.Express
  server.disable('x-powered-by')
  server.use((req: Request, res: Response, next: NextFunction) => {
    res.set({
      'Content-Security-Policy':
        "default-src 'self'; img-src 'self' data:; style-src 'self' 'unsafe-inline'; base-uri 'none'; frame-ancestors 'none'; object-src 'none'",
      'X-Content-Type-Options': 'nosniff',
      'Referrer-Policy': 'no-referrer',
    })
    next()
  })
  server.use(
    '/api/auth',
    rateLimit({
      windowMs: 60_000,
      limit: 30,
      message: { error: 'RATE_LIMIT' },
      legacyHeaders: false,
      standardHeaders: true,
    }),
  )
  server.use('/api', express.raw({ type: 'application/json', inflate: false, limit: '8kb' }))
  const swagger = require('swagger-ui-dist').getAbsoluteFSPath()
  for (const file of ['swagger-ui.css', 'swagger-ui-bundle.js']) {
    server.get('/docs/' + file, (_, res) => res.sendFile(resolve(swagger, file)))
  }
  server.use(express.static(resolve(__dirname, '../../web/dist')))
  await app.listen(8080, '0.0.0.0')
}
void main()
