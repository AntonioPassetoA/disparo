import { NextRequest, NextResponse } from 'next/server'
import { getWhatsAppCredentials } from '@/lib/whatsapp-credentials'
import { supabase } from '@/lib/supabase'

// LOCAL DEV MOCK: when MOCK_META_API=true, list templates from the local DB
// instead of calling Meta. Lets the "Aprovados (Meta)" tab work offline.
async function fetchTemplatesFromLocalMock() {
  const { data, error } = await supabase
    .from('template_project_items')
    .select('name, content, header, footer, buttons, category, language, meta_id, meta_status, updated_at, created_at')
    .not('meta_id', 'is', null)
    .order('updated_at', { ascending: false })

  if (error) throw new Error(error.message)

  type Row = {
    name: string
    content: string
    header?: { format?: string; text?: string } | null
    footer?: { text?: string } | null
    buttons?: Array<{ type: string; text: string; url?: string }> | null
    category?: string | null
    language?: string | null
    meta_id?: string | null
    meta_status?: string | null
    updated_at?: string | null
    created_at?: string | null
  }

  return ((data || []) as Row[]).map((row) => {
    const components: MetaTemplateComponent[] = []
    if (row.header?.text) {
      components.push({ type: 'HEADER', format: row.header.format || 'TEXT', text: row.header.text })
    }
    components.push({ type: 'BODY', text: row.content })
    if (row.footer?.text) {
      components.push({ type: 'FOOTER', text: row.footer.text })
    }
    if (row.buttons && row.buttons.length > 0) {
      components.push({ type: 'BUTTONS', buttons: row.buttons })
    }
    return {
      id: row.name,
      name: row.name,
      category: row.category || 'UTILITY',
      language: row.language || 'pt_BR',
      status: row.meta_status || 'APPROVED',
      content: row.content,
      preview: row.content,
      lastUpdated: row.updated_at || row.created_at,
      components,
    }
  })
}

interface MetaTemplateComponent {
  type: 'HEADER' | 'BODY' | 'FOOTER' | 'BUTTONS'
  format?: string
  text?: string
  buttons?: Array<{ type: string; text: string; url?: string; phone_number?: string }>
}

interface MetaTemplate {
  name: string
  status: string
  language: string
  category: string
  components: MetaTemplateComponent[]
  last_updated_time: string
}

// Helper to fetch ALL templates from Meta API (with pagination)
async function fetchTemplatesFromMeta(businessAccountId: string, accessToken: string) {
  const allTemplates: MetaTemplate[] = []
  let nextUrl: string | null = `https://graph.facebook.com/v24.0/${businessAccountId}/message_templates?fields=name,status,language,category,components,last_updated_time&limit=100`
  
  // Paginate through all results
  while (nextUrl) {
    const res: Response = await fetch(nextUrl, {
      headers: { 'Authorization': `Bearer ${accessToken}` }
    })

    if (!res.ok) {
      const error = await res.json()
      throw new Error(error.error?.message || 'Failed to fetch templates')
    }

    const data = await res.json()
    allTemplates.push(...(data.data || []))
    
    // Check for next page
    nextUrl = data.paging?.next || null
  }

  // Transform Meta format to our App format
  return allTemplates.map((t: MetaTemplate) => {
    const bodyComponent = t.components.find((c: MetaTemplateComponent) => c.type === 'BODY')
    return {
      id: t.name,
      name: t.name,
      category: t.category,
      language: t.language,
      status: t.status,
      content: bodyComponent?.text || 'No content',
      preview: bodyComponent?.text || '',
      lastUpdated: t.last_updated_time,
      components: t.components
    }
  })
}

// GET /api/templates - Fetch templates using Redis credentials
export async function GET() {
  try {
    // LOCAL DEV: return locally mock-approved templates
    if (process.env.MOCK_META_API === 'true') {
      const templates = await fetchTemplatesFromLocalMock()
      return NextResponse.json(templates, {
        headers: { 'Cache-Control': 'no-store' },
      })
    }

    const credentials = await getWhatsAppCredentials()

    if (!credentials?.businessAccountId || !credentials?.accessToken) {
      return NextResponse.json(
        { error: 'Credenciais não configuradas. Configure em Configurações.' },
        { status: 401 }
      )
    }

    const templates = await fetchTemplatesFromMeta(
      credentials.businessAccountId,
      credentials.accessToken
    )
    
    return NextResponse.json(templates, {
      headers: {
        'Cache-Control': 'public, s-maxage=300, stale-while-revalidate=600'
      }
    })
  } catch (error) {
    console.error('Meta API Error:', error)
    return NextResponse.json(
      { error: error instanceof Error ? error.message : 'Internal Server Error' }, 
      { status: 500 }
    )
  }
}

// POST /api/templates - Fetch templates (with optional body credentials, fallback to Redis)
export async function POST(request: NextRequest) {
  // LOCAL DEV: return locally mock-approved templates
  if (process.env.MOCK_META_API === 'true') {
    try {
      const templates = await fetchTemplatesFromLocalMock()
      return NextResponse.json(templates)
    } catch (error) {
      return NextResponse.json(
        { error: error instanceof Error ? error.message : 'Local DB error' },
        { status: 500 }
      )
    }
  }

  let businessAccountId: string | undefined
  let accessToken: string | undefined

  // Try to get from request body first
  try {
    const body = await request.json()
    // Only use if they look like real credentials (not masked)
    if (body.businessAccountId && body.accessToken && !body.accessToken.includes('***')) {
      businessAccountId = body.businessAccountId
      accessToken = body.accessToken
    }
  } catch {
    // Empty body, will use Redis
  }

  // Fallback to Redis credentials
  if (!businessAccountId || !accessToken) {
    const credentials = await getWhatsAppCredentials()
    if (credentials) {
      businessAccountId = credentials.businessAccountId
      accessToken = credentials.accessToken
    }
  }

  if (!businessAccountId || !accessToken) {
    return NextResponse.json(
      { error: 'Credenciais não configuradas. Configure em Configurações.' }, 
      { status: 401 }
    )
  }

  try {
    const templates = await fetchTemplatesFromMeta(businessAccountId, accessToken)
    return NextResponse.json(templates)
  } catch (error) {
    console.error('Meta API Error:', error)
    return NextResponse.json(
      { error: error instanceof Error ? error.message : 'Internal Server Error' }, 
      { status: 500 }
    )
  }
}
