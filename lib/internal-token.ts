import { createHash, timingSafeEqual } from 'crypto'

// Token para chamadas internas servidor → servidor (ex.: dispatch → workflow-local).
// É derivado do MASTER_PASSWORD, então só quem roda o servidor consegue gerá-lo.
// Sem MASTER_PASSWORD configurado, nenhuma chamada interna é aceita.
export const INTERNAL_TOKEN_HEADER = 'x-internal-token'

export function getInternalToken(): string | null {
  const secret = process.env.MASTER_PASSWORD
  if (!secret) return null
  return createHash('sha256').update(`smartzap-internal:${secret}`).digest('hex')
}

export function isValidInternalToken(received: string | null): boolean {
  const expected = getInternalToken()
  if (!expected || !received) return false
  const a = Buffer.from(received)
  const b = Buffer.from(expected)
  return a.length === b.length && timingSafeEqual(a, b)
}
