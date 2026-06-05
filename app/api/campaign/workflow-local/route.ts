import { NextRequest, NextResponse } from 'next/server'
import { campaignDb } from '@/lib/supabase-db'
import { supabase } from '@/lib/supabase'
import { CampaignStatus } from '@/types'
import { getUserFriendlyMessage } from '@/lib/whatsapp-errors'
import { isBaileysConnected, sendBaileysText } from '@/lib/baileys/client'

// Local-only inline dispatcher. Mirrors what /api/campaign/workflow does but
// without @upstash/workflow's QStash callbacks — those require a real QStash
// token even when the body is mocked, which makes localhost dev impossible.
// Refuses to run outside localhost/127.0.0.1 to avoid being abused in prod.

interface Contact { phone: string; name: string }
interface Body {
  campaignId: string
  templateName: string
  contacts: Contact[]
  templateVariables?: string[]
  phoneNumberId: string
  accessToken: string
}

function buildBodyParameters(contactName: string, vars: string[] = []) {
  return [
    { type: 'text', text: contactName || 'Cliente' },
    ...vars.map(v => ({ type: 'text', text: v || '' })),
  ]
}

/** Substitute {{1}}, {{2}}, ... in a template body — used when sending via Baileys. */
function renderTemplate(body: string, contactName: string, vars: string[] = []): string {
  const values = [contactName || 'Cliente', ...vars]
  return body.replace(/\{\{(\d+)\}\}/g, (_, idx) => values[Number(idx) - 1] ?? '')
}

async function updateContactStatus(
  campaignId: string,
  phone: string,
  status: 'sent' | 'failed',
  messageId?: string,
  error?: string,
) {
  await supabase
    .from('campaign_contacts')
    .update({
      status,
      sent_at: new Date().toISOString(),
      message_id: messageId || null,
      error: error || null,
    })
    .eq('campaign_id', campaignId)
    .eq('phone', phone)
}

export async function POST(request: NextRequest) {
  const host = request.headers.get('host') || ''
  const isLocal = host.startsWith('localhost') || host.startsWith('127.0.0.1')
  if (!isLocal) {
    return NextResponse.json({ error: 'workflow-local is localhost-only' }, { status: 403 })
  }

  const body = (await request.json()) as Body
  const { campaignId, templateName, contacts, templateVariables = [], phoneNumberId, accessToken } = body

  await campaignDb.updateStatus(campaignId, {
    status: CampaignStatus.SENDING,
    startedAt: new Date().toISOString(),
  })

  const mockMeta = process.env.MOCK_META_API === 'true'
  const useBaileys = isBaileysConnected()
  let sent = 0
  let failed = 0

  // For Baileys we need the template body text — Meta accepts {{n}} placeholders
  // but Baileys sends raw text, so we resolve them client-side.
  let templateBody: string | null = null
  if (useBaileys) {
    const { data: tpl } = await supabase
      .from('template_project_items')
      .select('content')
      .eq('name', templateName)
      .maybeSingle()
    templateBody = tpl?.content || null
  }

  for (const contact of contacts) {
    const { data: cur } = await supabase
      .from('campaigns')
      .select('status')
      .eq('id', campaignId)
      .single()
    if (cur?.status === CampaignStatus.PAUSED) {
      console.log(`[workflow-local] paused, skipping rest`)
      break
    }

    try {
      // PRIORITY 1: Baileys (real WhatsApp via QR-paired session)
      if (useBaileys && templateBody) {
        const rendered = renderTemplate(templateBody, contact.name, templateVariables)
        const waId = await sendBaileysText(contact.phone, rendered)
        await updateContactStatus(campaignId, contact.phone, 'sent', waId || `baileys_${Date.now()}`)
        sent++
        // Small throttle to look more human and stay under spam thresholds
        await new Promise((r) => setTimeout(r, 800))
        continue
      }

      // PRIORITY 2: Meta API (real or mocked)
      const bodyParameters = buildBodyParameters(contact.name, templateVariables)
      const response: Response = mockMeta
        ? new Response(
            JSON.stringify({
              messages: [{ id: `wamid.mock_${Date.now()}_${Math.random().toString(36).slice(2, 8)}` }],
            }),
            { status: 200, headers: { 'content-type': 'application/json' } },
          )
        : await fetch(`https://graph.facebook.com/v24.0/${phoneNumberId}/messages`, {
            method: 'POST',
            headers: { Authorization: `Bearer ${accessToken}`, 'Content-Type': 'application/json' },
            body: JSON.stringify({
              messaging_product: 'whatsapp',
              to: contact.phone,
              type: 'template',
              template: {
                name: templateName,
                language: { code: 'pt_BR' },
                components: [{ type: 'body', parameters: bodyParameters }],
              },
            }),
          })

      const data = await response.json()
      if (response.ok && data.messages?.[0]?.id) {
        await updateContactStatus(campaignId, contact.phone, 'sent', data.messages[0].id)
        sent++
      } else {
        const code = data.error?.code || 0
        const msg = getUserFriendlyMessage(code) || data.error?.message || 'Unknown error'
        await updateContactStatus(campaignId, contact.phone, 'failed', undefined, `(#${code}) ${msg}`)
        failed++
      }
    } catch (err) {
      const msg = err instanceof Error ? err.message : 'Erro desconhecido'
      await updateContactStatus(campaignId, contact.phone, 'failed', undefined, msg)
      failed++
    }
  }

  const campaign = await campaignDb.getById(campaignId)
  const totalSent = (campaign?.sent ?? 0) + sent
  const totalFailed = (campaign?.failed ?? 0) + failed
  const finalStatus =
    campaign && totalFailed === campaign.recipients && campaign.recipients > 0
      ? CampaignStatus.FAILED
      : CampaignStatus.COMPLETED

  await campaignDb.updateStatus(campaignId, {
    sent: totalSent,
    failed: totalFailed,
    status: finalStatus,
    completedAt: new Date().toISOString(),
  })

  return NextResponse.json({ status: 'completed', sent, failed })
}
