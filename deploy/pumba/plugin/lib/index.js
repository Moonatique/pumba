import { readFileSync } from 'node:fs'
import { join } from 'node:path'

export const name = 'pumba-updates'

export function apply(ctx) {
  ctx.router().get('/status', (_request, response) => {
    if (!ctx.user()?.is_superadmin) return response.status(403).json({ error: 'Admin access required' })
    response.set('Cache-Control', 'no-store')
    try {
      return response.json(JSON.parse(readFileSync(join(ctx.storage.dir, 'status.json'), 'utf8')))
    } catch {
      return response.json({ phase: 'unavailable' })
    }
  })
}
