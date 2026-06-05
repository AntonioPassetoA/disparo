import { NextResponse } from 'next/server'
import { stopBaileys } from '@/lib/baileys/client'

export async function POST() {
  try {
    await stopBaileys()
    return NextResponse.json({ success: true })
  } catch (err) {
    return NextResponse.json(
      { error: err instanceof Error ? err.message : 'Falha ao desconectar' },
      { status: 500 },
    )
  }
}
