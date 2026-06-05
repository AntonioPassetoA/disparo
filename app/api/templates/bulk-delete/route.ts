import { NextRequest, NextResponse } from 'next/server'
import { getWhatsAppCredentials } from '@/lib/whatsapp-credentials'
import { supabase } from '@/lib/supabase'
import { z } from 'zod'

const BulkDeleteSchema = z.object({
  names: z.array(z.string()).min(1, 'Selecione pelo menos um template')
})

/**
 * POST /api/templates/bulk-delete
 * Delete multiple templates from Meta
 */
export async function POST(request: NextRequest) {
  try {
    const body = await request.json()
    const validation = BulkDeleteSchema.safeParse(body)

    if (!validation.success) {
      return NextResponse.json(
        { error: validation.error.issues[0].message },
        { status: 400 }
      )
    }

    const { names } = validation.data

    // LOCAL DEV MOCK: clear meta_id locally for the named templates.
    if (process.env.MOCK_META_API === 'true') {
      const { data, error } = await supabase
        .from('template_project_items')
        .update({ meta_id: null, meta_status: null })
        .in('name', names)
        .select('name')
      if (error) {
        return NextResponse.json({ error: error.message }, { status: 500 })
      }
      const deletedNames = (data || []).map((r) => r.name as string)
      return NextResponse.json({
        total: names.length,
        deleted: deletedNames.length,
        failed: names.length - deletedNames.length,
        success: deletedNames,
        errors: names
          .filter((n) => !deletedNames.includes(n))
          .map((n) => ({ name: n, error: 'Não encontrado no mock local' })),
      })
    }

    const credentials = await getWhatsAppCredentials()

    if (!credentials?.businessAccountId || !credentials?.accessToken) {
      return NextResponse.json(
        { error: 'Credenciais não configuradas' },
        { status: 401 }
      )
    }

    const results = {
      total: names.length,
      deleted: 0,
      failed: 0,
      success: [] as string[],
      errors: [] as Array<{ name: string; error: string }>
    }

    // Delete each template
    for (const name of names) {
      try {
        const response = await fetch(
          `https://graph.facebook.com/v24.0/${credentials.businessAccountId}/message_templates?name=${encodeURIComponent(name)}`,
          {
            method: 'DELETE',
            headers: {
              'Authorization': `Bearer ${credentials.accessToken}`
            }
          }
        )

        const data = await response.json()

        if (response.ok && data.success) {
          results.deleted++
          results.success.push(name)
        } else {
          results.failed++
          results.errors.push({
            name,
            error: data.error?.message || 'Erro desconhecido'
          })
        }
      } catch (error) {
        results.failed++
        results.errors.push({
          name,
          error: error instanceof Error ? error.message : 'Erro de conexão'
        })
      }
    }

    return NextResponse.json(results)

  } catch (error) {
    console.error('Bulk delete error:', error)
    return NextResponse.json(
      { error: 'Falha ao deletar templates' },
      { status: 500 }
    )
  }
}
