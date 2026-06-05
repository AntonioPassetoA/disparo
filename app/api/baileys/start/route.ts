import { NextResponse } from 'next/server'
import { startBaileys } from '@/lib/baileys/client'

// POST /api/baileys/start — initiates Baileys connection (idempotent).
// Returns current status. The UI polls /api/baileys/status afterwards to
// pick up the QR code or connected state.
export async function POST() {
  try {
    const state = await startBaileys()
    return NextResponse.json(state)
  } catch (err) {
    return NextResponse.json(
      { error: err instanceof Error ? err.message : 'Falha ao iniciar Baileys' },
      { status: 500 },
    )
  }
}
