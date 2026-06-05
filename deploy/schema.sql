-- ============================================================================
-- Disparo - Production schema
-- Adapted from local _local-db/01-schema.sql
-- Differences:
--   - Adds `authenticator` role (used by PostgREST to switch roles per JWT)
--   - All roles get NOLOGIN except authenticator (which logs in with a password
--     set later by install.sh)
-- ============================================================================

CREATE SCHEMA IF NOT EXISTS disparo;

DO $$ BEGIN
  IF NOT EXISTS (SELECT FROM pg_roles WHERE rolname = 'anon') THEN
    CREATE ROLE anon NOLOGIN NOINHERIT;
  END IF;
  IF NOT EXISTS (SELECT FROM pg_roles WHERE rolname = 'authenticated') THEN
    CREATE ROLE authenticated NOLOGIN NOINHERIT;
  END IF;
  IF NOT EXISTS (SELECT FROM pg_roles WHERE rolname = 'service_role') THEN
    CREATE ROLE service_role NOLOGIN NOINHERIT BYPASSRLS;
  END IF;
  IF NOT EXISTS (SELECT FROM pg_roles WHERE rolname = 'authenticator') THEN
    -- Created without password; install.sh sets the password and grants
    CREATE ROLE authenticator NOINHERIT LOGIN;
  END IF;
END $$;

-- authenticator can switch to the JWT-claimed role
GRANT anon, authenticated, service_role TO authenticator;

GRANT USAGE ON SCHEMA disparo TO anon, authenticated, service_role;

SET search_path TO disparo, public;

CREATE EXTENSION IF NOT EXISTS "uuid-ossp";

-- =============================================================================
-- CAMPAIGNS
-- =============================================================================
CREATE TABLE IF NOT EXISTS disparo.campaigns (
  id TEXT PRIMARY KEY DEFAULT concat('c_', replace(uuid_generate_v4()::text, '-', '')::text),
  name TEXT NOT NULL,
  status TEXT NOT NULL DEFAULT 'Rascunho',
  template_name TEXT,
  template_id TEXT,
  template_variables JSONB,
  scheduled_date TIMESTAMPTZ,
  created_at TIMESTAMPTZ NOT NULL DEFAULT NOW(),
  updated_at TIMESTAMPTZ,
  started_at TIMESTAMPTZ,
  completed_at TIMESTAMPTZ,
  total_recipients INTEGER DEFAULT 0,
  sent INTEGER DEFAULT 0,
  delivered INTEGER DEFAULT 0,
  read INTEGER DEFAULT 0,
  failed INTEGER DEFAULT 0
);
CREATE INDEX IF NOT EXISTS idx_campaigns_status ON disparo.campaigns(status);
CREATE INDEX IF NOT EXISTS idx_campaigns_created_at ON disparo.campaigns(created_at DESC);

-- =============================================================================
-- CONTACTS
-- =============================================================================
CREATE TABLE IF NOT EXISTS disparo.contacts (
  id TEXT PRIMARY KEY DEFAULT concat('ct_', replace(uuid_generate_v4()::text, '-', '')::text),
  name TEXT NOT NULL DEFAULT '',
  phone TEXT NOT NULL UNIQUE,
  email TEXT,
  status TEXT DEFAULT 'Opt-in',
  tags JSONB DEFAULT '[]'::jsonb,
  notes TEXT,
  created_at TIMESTAMPTZ NOT NULL DEFAULT NOW(),
  updated_at TIMESTAMPTZ
);
CREATE INDEX IF NOT EXISTS idx_contacts_phone ON disparo.contacts(phone);
CREATE INDEX IF NOT EXISTS idx_contacts_status ON disparo.contacts(status);

-- =============================================================================
-- CAMPAIGN CONTACTS
-- =============================================================================
CREATE TABLE IF NOT EXISTS disparo.campaign_contacts (
  id TEXT PRIMARY KEY DEFAULT concat('cc_', replace(uuid_generate_v4()::text, '-', '')::text),
  campaign_id TEXT NOT NULL REFERENCES disparo.campaigns(id) ON DELETE CASCADE,
  contact_id TEXT,
  phone TEXT NOT NULL,
  name TEXT,
  status TEXT DEFAULT 'pending',
  message_id TEXT,
  sent_at TIMESTAMPTZ,
  delivered_at TIMESTAMPTZ,
  read_at TIMESTAMPTZ,
  failed_at TIMESTAMPTZ,
  error TEXT,
  failure_code INTEGER,
  failure_reason TEXT,
  UNIQUE(campaign_id, phone)
);
CREATE INDEX IF NOT EXISTS idx_campaign_contacts_campaign ON disparo.campaign_contacts(campaign_id);
CREATE INDEX IF NOT EXISTS idx_campaign_contacts_status ON disparo.campaign_contacts(status);
CREATE INDEX IF NOT EXISTS idx_campaign_contacts_failure ON disparo.campaign_contacts(failure_code);

-- =============================================================================
-- TEMPLATES
-- =============================================================================
CREATE TABLE IF NOT EXISTS disparo.templates (
  id TEXT PRIMARY KEY DEFAULT concat('tpl_', replace(uuid_generate_v4()::text, '-', '')::text),
  name TEXT NOT NULL UNIQUE,
  category TEXT,
  language TEXT DEFAULT 'pt_BR',
  status TEXT,
  components JSONB,
  created_at TIMESTAMPTZ NOT NULL DEFAULT NOW(),
  updated_at TIMESTAMPTZ
);
CREATE INDEX IF NOT EXISTS idx_templates_name ON disparo.templates(name);
CREATE INDEX IF NOT EXISTS idx_templates_status ON disparo.templates(status);

-- =============================================================================
-- SETTINGS
-- =============================================================================
CREATE TABLE IF NOT EXISTS disparo.settings (
  key TEXT PRIMARY KEY,
  value TEXT NOT NULL,
  updated_at TIMESTAMPTZ DEFAULT NOW()
);

-- =============================================================================
-- ACCOUNT ALERTS
-- =============================================================================
CREATE TABLE IF NOT EXISTS disparo.account_alerts (
  id TEXT PRIMARY KEY DEFAULT concat('alert_', replace(uuid_generate_v4()::text, '-', '')::text),
  type TEXT NOT NULL,
  code INTEGER,
  message TEXT NOT NULL,
  details JSONB,
  dismissed BOOLEAN DEFAULT FALSE,
  created_at TIMESTAMPTZ NOT NULL DEFAULT NOW()
);
CREATE INDEX IF NOT EXISTS idx_account_alerts_type ON disparo.account_alerts(type);
CREATE INDEX IF NOT EXISTS idx_account_alerts_dismissed ON disparo.account_alerts(dismissed);
CREATE INDEX IF NOT EXISTS idx_account_alerts_dismissed_created ON disparo.account_alerts (dismissed, created_at DESC);

-- =============================================================================
-- BOTS / FLOWS / CONVERSATIONS / MESSAGES / VARIABLES
-- =============================================================================
CREATE TABLE IF NOT EXISTS disparo.bots (
  id TEXT PRIMARY KEY DEFAULT concat('bot_', replace(uuid_generate_v4()::text, '-', '')::text),
  name TEXT NOT NULL,
  phone_number_id TEXT NOT NULL,
  flow_id TEXT,
  status TEXT DEFAULT 'draft',
  welcome_message TEXT,
  fallback_message TEXT,
  session_timeout_minutes INTEGER DEFAULT 30,
  trigger_keywords JSONB,
  created_at TIMESTAMPTZ NOT NULL DEFAULT NOW(),
  updated_at TIMESTAMPTZ
);
CREATE INDEX IF NOT EXISTS idx_bots_phone_number_id ON disparo.bots(phone_number_id);
CREATE INDEX IF NOT EXISTS idx_bots_status ON disparo.bots(status);

CREATE TABLE IF NOT EXISTS disparo.flows (
  id TEXT PRIMARY KEY DEFAULT concat('flow_', replace(uuid_generate_v4()::text, '-', '')::text),
  bot_id TEXT NOT NULL REFERENCES disparo.bots(id) ON DELETE CASCADE,
  name TEXT NOT NULL,
  nodes JSONB NOT NULL DEFAULT '[]'::jsonb,
  edges JSONB NOT NULL DEFAULT '[]'::jsonb,
  version INTEGER DEFAULT 1,
  status TEXT DEFAULT 'draft',
  is_main_flow BOOLEAN DEFAULT FALSE,
  created_at TIMESTAMPTZ NOT NULL DEFAULT NOW(),
  updated_at TIMESTAMPTZ
);
CREATE INDEX IF NOT EXISTS idx_flows_bot_id ON disparo.flows(bot_id);
CREATE INDEX IF NOT EXISTS idx_flows_status ON disparo.flows(status);

CREATE TABLE IF NOT EXISTS disparo.bot_conversations (
  id TEXT PRIMARY KEY DEFAULT concat('conv_', replace(uuid_generate_v4()::text, '-', '')::text),
  bot_id TEXT NOT NULL REFERENCES disparo.bots(id) ON DELETE CASCADE,
  contact_phone TEXT NOT NULL,
  contact_name TEXT,
  current_node_id TEXT,
  status TEXT DEFAULT 'active',
  assigned_operator_id TEXT,
  csw_started_at TIMESTAMPTZ,
  csw_expires_at TIMESTAMPTZ,
  last_message_at TIMESTAMPTZ,
  created_at TIMESTAMPTZ NOT NULL DEFAULT NOW(),
  updated_at TIMESTAMPTZ
);
CREATE INDEX IF NOT EXISTS idx_bot_conversations_bot_id ON disparo.bot_conversations(bot_id);
CREATE INDEX IF NOT EXISTS idx_bot_conversations_contact ON disparo.bot_conversations(contact_phone);
CREATE INDEX IF NOT EXISTS idx_bot_conversations_status ON disparo.bot_conversations(status);
CREATE INDEX IF NOT EXISTS idx_bot_conversations_last_message ON disparo.bot_conversations(last_message_at DESC);

CREATE TABLE IF NOT EXISTS disparo.bot_messages (
  id TEXT PRIMARY KEY DEFAULT concat('msg_', replace(uuid_generate_v4()::text, '-', '')::text),
  conversation_id TEXT NOT NULL REFERENCES disparo.bot_conversations(id) ON DELETE CASCADE,
  wa_message_id TEXT,
  direction TEXT NOT NULL,
  origin TEXT NOT NULL,
  type TEXT NOT NULL,
  content JSONB NOT NULL,
  status TEXT DEFAULT 'pending',
  error TEXT,
  created_at TIMESTAMPTZ NOT NULL DEFAULT NOW(),
  delivered_at TIMESTAMPTZ,
  read_at TIMESTAMPTZ
);
CREATE INDEX IF NOT EXISTS idx_bot_messages_conversation ON disparo.bot_messages(conversation_id);
CREATE INDEX IF NOT EXISTS idx_bot_messages_wa_id ON disparo.bot_messages(wa_message_id);
CREATE INDEX IF NOT EXISTS idx_bot_messages_created ON disparo.bot_messages(created_at DESC);

CREATE TABLE IF NOT EXISTS disparo.conversation_variables (
  id TEXT PRIMARY KEY DEFAULT concat('var_', replace(uuid_generate_v4()::text, '-', '')::text),
  conversation_id TEXT NOT NULL REFERENCES disparo.bot_conversations(id) ON DELETE CASCADE,
  key TEXT NOT NULL,
  value TEXT NOT NULL,
  collected_at TIMESTAMPTZ DEFAULT NOW(),
  UNIQUE(conversation_id, key)
);
CREATE INDEX IF NOT EXISTS idx_conversation_variables_conv ON disparo.conversation_variables(conversation_id);

-- =============================================================================
-- AI AGENTS / TOOLS / EXECUTIONS
-- =============================================================================
CREATE TABLE IF NOT EXISTS disparo.ai_agents (
  id TEXT PRIMARY KEY DEFAULT concat('agent_', replace(uuid_generate_v4()::text, '-', '')::text),
  name TEXT NOT NULL,
  system_prompt TEXT NOT NULL,
  model TEXT DEFAULT 'gpt-4o-mini',
  max_tokens INTEGER DEFAULT 500,
  temperature NUMERIC(3,2) DEFAULT 0.7,
  created_at TIMESTAMPTZ NOT NULL DEFAULT NOW(),
  updated_at TIMESTAMPTZ
);

CREATE TABLE IF NOT EXISTS disparo.ai_tools (
  id TEXT PRIMARY KEY DEFAULT concat('tool_', replace(uuid_generate_v4()::text, '-', '')::text),
  agent_id TEXT NOT NULL REFERENCES disparo.ai_agents(id) ON DELETE CASCADE,
  name TEXT NOT NULL,
  description TEXT NOT NULL,
  parameters_schema JSONB NOT NULL,
  webhook_url TEXT NOT NULL,
  timeout_ms INTEGER DEFAULT 10000,
  created_at TIMESTAMPTZ NOT NULL DEFAULT NOW()
);
CREATE INDEX IF NOT EXISTS idx_ai_tools_agent ON disparo.ai_tools(agent_id);

CREATE TABLE IF NOT EXISTS disparo.tool_executions (
  id TEXT PRIMARY KEY DEFAULT concat('exec_', replace(uuid_generate_v4()::text, '-', '')::text),
  tool_id TEXT NOT NULL REFERENCES disparo.ai_tools(id) ON DELETE CASCADE,
  conversation_id TEXT NOT NULL,
  input JSONB NOT NULL,
  output JSONB,
  duration_ms INTEGER,
  status TEXT DEFAULT 'pending',
  error TEXT,
  created_at TIMESTAMPTZ NOT NULL DEFAULT NOW()
);
CREATE INDEX IF NOT EXISTS idx_tool_executions_tool ON disparo.tool_executions(tool_id);
CREATE INDEX IF NOT EXISTS idx_tool_executions_conversation ON disparo.tool_executions(conversation_id);

-- =============================================================================
-- FLOW / NODE EXECUTIONS
-- =============================================================================
CREATE TABLE IF NOT EXISTS disparo.flow_executions (
  id TEXT PRIMARY KEY DEFAULT concat('fexec_', replace(uuid_generate_v4()::text, '-', '')::text),
  flow_id TEXT NOT NULL REFERENCES disparo.flows(id) ON DELETE CASCADE,
  mode TEXT NOT NULL,
  status TEXT DEFAULT 'pending',
  trigger_source TEXT,
  contact_count INTEGER DEFAULT 0,
  sent_count INTEGER DEFAULT 0,
  delivered_count INTEGER DEFAULT 0,
  read_count INTEGER DEFAULT 0,
  failed_count INTEGER DEFAULT 0,
  started_at TIMESTAMPTZ,
  completed_at TIMESTAMPTZ,
  paused_at TIMESTAMPTZ,
  error_code INTEGER,
  error_message TEXT,
  metadata JSONB,
  created_at TIMESTAMPTZ NOT NULL DEFAULT NOW(),
  updated_at TIMESTAMPTZ
);
CREATE INDEX IF NOT EXISTS idx_flow_executions_flow ON disparo.flow_executions(flow_id);
CREATE INDEX IF NOT EXISTS idx_flow_executions_status ON disparo.flow_executions(status);

CREATE TABLE IF NOT EXISTS disparo.node_executions (
  id TEXT PRIMARY KEY DEFAULT concat('nexec_', replace(uuid_generate_v4()::text, '-', '')::text),
  execution_id TEXT NOT NULL REFERENCES disparo.flow_executions(id) ON DELETE CASCADE,
  node_id TEXT NOT NULL,
  node_type TEXT NOT NULL,
  contact_phone TEXT,
  status TEXT DEFAULT 'pending',
  input JSONB,
  output JSONB,
  whatsapp_message_id TEXT,
  error_code INTEGER,
  error_message TEXT,
  duration_ms INTEGER,
  retry_count INTEGER DEFAULT 0,
  started_at TIMESTAMPTZ,
  completed_at TIMESTAMPTZ,
  created_at TIMESTAMPTZ NOT NULL DEFAULT NOW()
);
CREATE INDEX IF NOT EXISTS idx_node_executions_execution ON disparo.node_executions(execution_id);
CREATE INDEX IF NOT EXISTS idx_node_executions_node ON disparo.node_executions(node_id);
CREATE INDEX IF NOT EXISTS idx_node_executions_status ON disparo.node_executions(status);

-- =============================================================================
-- TEMPLATE PROJECTS
-- =============================================================================
CREATE TABLE IF NOT EXISTS disparo.template_projects (
  id TEXT PRIMARY KEY DEFAULT concat('proj_', replace(uuid_generate_v4()::text, '-', '')::text),
  title TEXT NOT NULL,
  prompt TEXT NOT NULL,
  status TEXT DEFAULT 'draft',
  template_count INTEGER DEFAULT 0,
  approved_count INTEGER DEFAULT 0,
  user_id UUID,
  created_at TIMESTAMPTZ DEFAULT NOW(),
  updated_at TIMESTAMPTZ DEFAULT NOW()
);

CREATE TABLE IF NOT EXISTS disparo.template_project_items (
  id TEXT PRIMARY KEY DEFAULT concat('item_', replace(uuid_generate_v4()::text, '-', '')::text),
  project_id TEXT NOT NULL REFERENCES disparo.template_projects(id) ON DELETE CASCADE,
  name TEXT NOT NULL,
  content TEXT NOT NULL,
  category TEXT DEFAULT 'UTILITY',
  meta_id TEXT,
  meta_status TEXT,
  header JSONB,
  footer JSONB,
  buttons JSONB,
  language TEXT DEFAULT 'pt_BR',
  created_at TIMESTAMPTZ DEFAULT NOW(),
  updated_at TIMESTAMPTZ DEFAULT NOW()
);

CREATE INDEX IF NOT EXISTS idx_template_projects_user ON disparo.template_projects(user_id);
CREATE INDEX IF NOT EXISTS idx_template_projects_created ON disparo.template_projects(created_at DESC);
CREATE INDEX IF NOT EXISTS idx_template_project_items_project ON disparo.template_project_items(project_id);

-- =============================================================================
-- DASHBOARD STATS RPC
-- =============================================================================
CREATE OR REPLACE FUNCTION disparo.get_dashboard_stats()
RETURNS json
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = disparo, public
AS $$
DECLARE
  total_sent bigint;
  total_delivered bigint;
  total_read bigint;
  total_failed bigint;
  active_campaigns bigint;
  delivery_rate integer;
BEGIN
  SELECT coalesce(sum(sent),0), coalesce(sum(delivered),0), coalesce(sum(read),0), coalesce(sum(failed),0)
    INTO total_sent, total_delivered, total_read, total_failed
    FROM disparo.campaigns;

  SELECT count(*) INTO active_campaigns
    FROM disparo.campaigns
    WHERE status IN ('Enviando', 'Agendado');

  IF total_sent > 0 THEN
    delivery_rate := round((total_delivered::numeric / total_sent::numeric) * 100);
  ELSE
    delivery_rate := 0;
  END IF;

  RETURN json_build_object(
    'totalSent', total_sent,
    'totalDelivered', total_delivered,
    'totalRead', total_read,
    'totalFailed', total_failed,
    'activeCampaigns', active_campaigns,
    'deliveryRate', delivery_rate
  );
END;
$$;

-- =============================================================================
-- PERMISSIONS
-- =============================================================================
GRANT ALL ON ALL TABLES IN SCHEMA disparo TO service_role;
GRANT ALL ON ALL SEQUENCES IN SCHEMA disparo TO service_role;
GRANT ALL ON ALL ROUTINES IN SCHEMA disparo TO service_role;

GRANT SELECT, INSERT, UPDATE, DELETE ON ALL TABLES IN SCHEMA disparo TO anon, authenticated;
GRANT USAGE, SELECT ON ALL SEQUENCES IN SCHEMA disparo TO anon, authenticated;
GRANT EXECUTE ON ALL ROUTINES IN SCHEMA disparo TO anon, authenticated;

ALTER DEFAULT PRIVILEGES IN SCHEMA disparo GRANT ALL ON TABLES TO service_role;
ALTER DEFAULT PRIVILEGES IN SCHEMA disparo GRANT ALL ON SEQUENCES TO service_role;
ALTER DEFAULT PRIVILEGES IN SCHEMA disparo GRANT ALL ON ROUTINES TO service_role;
ALTER DEFAULT PRIVILEGES IN SCHEMA disparo GRANT SELECT, INSERT, UPDATE, DELETE ON TABLES TO anon, authenticated;
ALTER DEFAULT PRIVILEGES IN SCHEMA disparo GRANT USAGE, SELECT ON SEQUENCES TO anon, authenticated;
