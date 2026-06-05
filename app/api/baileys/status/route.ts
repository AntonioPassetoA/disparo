import { NextResponse } from 'next/server'
import { getBaileysStatus } from '@/lib/baileys/client'

export const dynamic = 'force-dynamic'

export async function GET() {
  return NextResponse.json(getBaileysStatus(), {
    headers: { 'Cache-Control': 'no-store' },
  })
}
