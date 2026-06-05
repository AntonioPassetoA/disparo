/**
 * Baileys (unofficial WhatsApp Web) singleton manager.
 *
 * IMPORTANT: this connects via reverse-engineered WhatsApp Web protocol —
 * outside Meta's official Cloud API. Using this for mass campaigns may get
 * the user's number banned. Coexists with Meta API as an alternative provider.
 *
 * Auth state is persisted to disk so the user only scans the QR once.
 * On Windows dev we save it under .disparo-data/baileys-auth; in prod the
 * BAILEYS_AUTH_DIR env var should point to a writable location.
 */

import path from 'node:path'
import fs from 'node:fs'
import { Boom } from '@hapi/boom'
import makeWASocket, {
  DisconnectReason,
  fetchLatestBaileysVersion,
  useMultiFileAuthState,
  type WASocket,
} from '@whiskeysockets/baileys'
import { toDataURL as qrToDataURL } from 'qrcode'

type Status = 'disconnected' | 'connecting' | 'qr' | 'connected'

interface State {
  status: Status
  qrDataUrl: string | null
  /** Phone number once connected (jid without @s.whatsapp.net) */
  me: string | null
  /** Last error message, if any */
  lastError: string | null
}

const state: State = {
  status: 'disconnected',
  qrDataUrl: null,
  me: null,
  lastError: null,
}

let sock: WASocket | null = null
let starting = false

function authDir(): string {
  if (process.env.BAILEYS_AUTH_DIR) return process.env.BAILEYS_AUTH_DIR
  // Dev default: sibling of the app, alongside Postgres data
  return path.resolve(process.cwd(), '..', '.disparo-data', 'baileys-auth')
}

/** Start (or resume) a Baileys connection. Idempotent. */
export async function startBaileys(): Promise<State> {
  if (sock && state.status === 'connected') return { ...state }
  if (starting) return { ...state }
  starting = true

  try {
    const dir = authDir()
    fs.mkdirSync(dir, { recursive: true })

    const { state: authState, saveCreds } = await useMultiFileAuthState(dir)
    const { version } = await fetchLatestBaileysVersion()

    sock = makeWASocket({
      version,
      auth: authState,
      printQRInTerminal: false,
      browser: ['Disparo', 'Chrome', '1.0.0'],
      syncFullHistory: false,
    })

    state.status = 'connecting'
    state.qrDataUrl = null
    state.lastError = null

    sock.ev.on('creds.update', saveCreds)

    sock.ev.on('connection.update', async (update) => {
      const { connection, lastDisconnect, qr } = update

      if (qr) {
        try {
          state.qrDataUrl = await qrToDataURL(qr, { margin: 1, width: 300 })
          state.status = 'qr'
        } catch (e) {
          state.lastError = e instanceof Error ? e.message : 'qr encode failed'
        }
      }

      if (connection === 'open') {
        state.status = 'connected'
        state.qrDataUrl = null
        state.me = sock?.user?.id?.split(':')[0] || sock?.user?.id || null
        console.log('[baileys] connected as', state.me)
      }

      if (connection === 'close') {
        const statusCode = (lastDisconnect?.error as Boom)?.output?.statusCode
        const shouldReconnect = statusCode !== DisconnectReason.loggedOut
        state.status = 'disconnected'
        state.qrDataUrl = null
        state.lastError = lastDisconnect?.error?.message || null
        console.log('[baileys] disconnected', { statusCode, shouldReconnect })
        sock = null
        if (shouldReconnect) {
          // Allow caller to retry; we don't auto-reconnect here to avoid loops
          // when the user is in the middle of scanning a new QR.
        }
      }
    })
  } catch (err) {
    state.status = 'disconnected'
    state.lastError = err instanceof Error ? err.message : 'unknown error'
    sock = null
    throw err
  } finally {
    starting = false
  }

  return { ...state }
}

export function getBaileysStatus(): State {
  return { ...state }
}

export async function stopBaileys(): Promise<void> {
  if (sock) {
    try {
      await sock.logout()
    } catch {
      // ignore — we still want to clear local state
    }
    sock = null
  }

  // Remove persisted creds so next start shows a fresh QR
  try {
    const dir = authDir()
    if (fs.existsSync(dir)) fs.rmSync(dir, { recursive: true, force: true })
  } catch (e) {
    console.warn('[baileys] failed to wipe auth dir:', e)
  }

  state.status = 'disconnected'
  state.qrDataUrl = null
  state.me = null
  state.lastError = null
}

export function isBaileysConnected(): boolean {
  return state.status === 'connected' && sock !== null
}

/** Send a plain text message. Returns the WA message ID. */
export async function sendBaileysText(phone: string, text: string): Promise<string> {
  if (!sock || state.status !== 'connected') {
    throw new Error('Baileys not connected')
  }
  // Normalize phone -> jid. Baileys expects e.g. "5511999111111@s.whatsapp.net"
  const digits = phone.replace(/\D/g, '')
  const jid = digits.includes('@') ? phone : `${digits}@s.whatsapp.net`
  const sent = await sock.sendMessage(jid, { text })
  return sent?.key?.id || ''
}
