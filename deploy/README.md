# Deploy Disparo na VPS

Stack final:
- Next.js (standalone) na porta `3002`
- PostgREST na porta `3001`
- Postgres 16 nativo na porta `5432`
- nginx faz proxy `https://disparo.airesults.cloud` → `:3002`

## Pré-requisitos

- VPS Ubuntu/Debian (assumido o `72.62.11.173` do plataformacrm)
- DNS A `disparo.airesults.cloud` → `72.62.11.173` (testar com `nslookup`)
- Acesso SSH root ou usuário com sudo
- Conta Upstash criada (Redis + QStash credentials anotadas)
- Conta Meta Business com app WhatsApp e credenciais anotadas

## Passo a passo

### 1. No VPS — instalar stack (uma vez só)

```bash
# Subir os arquivos de deploy pro VPS
scp -r deploy/ root@72.62.11.173:/tmp/disparo-deploy/

# Conectar e rodar o installer
ssh root@72.62.11.173
cd /tmp/disparo-deploy
sudo bash install.sh
```

O script faz:
- Instala Postgres 16, nginx, certbot, PostgREST
- Cria usuário sistema `disparo` e `postgrest`
- Cria DB `disparo_db`, schema `disparo`, roles (`anon`, `authenticated`, `service_role`, `authenticator`)
- Gera JWT secret e tokens
- Escreve `/etc/postgrest/disparo.conf`
- Cria systemd units (não inicia ainda)
- Cria nginx site (sem SSL ainda)
- Imprime os valores que você precisa colar no `.env.production`

### 2. No VPS — completar `.env.production`

O install.sh imprimiu os valores Postgres/PostgREST. Você adiciona os de fora (Meta, Upstash, OpenAI):

```bash
sudo nano /var/www/disparo/.env.production
# Cola tudo, salva
sudo chown disparo:disparo /var/www/disparo/.env.production
sudo chmod 600 /var/www/disparo/.env.production
```

Template completo em `.env.production.example`.

### 3. No VPS — SSL

```bash
sudo certbot --nginx -d disparo.airesults.cloud
# Se for primeira vez do certbot na máquina, ele pede email + termos
```

### 4. Localmente — build + deploy

Na sua máquina Windows, no diretório do projeto:

```powershell
# Build
npm run build

# Deploy pra VPS (usa o script que envia o standalone)
bash deploy/deploy-app.sh root@72.62.11.173
# (no PowerShell você precisa rodar via WSL ou Git Bash)
```

O `deploy-app.sh` faz scp do `.next/standalone/` + `.next/static/` + `public/` pra VPS, em `/var/www/disparo/`.

### 5. No VPS — iniciar serviços

```bash
sudo systemctl enable --now postgrest-disparo
sudo systemctl enable --now disparo
sudo systemctl status disparo
# Deve mostrar "active (running)"
```

### 6. Configurar webhook na Meta

- Em Meta Business → seu app WhatsApp → Configuração → Webhooks
- URL: `https://disparo.airesults.cloud/api/webhook`
- Verify token: mesmo valor do `WHATSAPP_VERIFY_TOKEN`
- Subscribir: `messages`, `message_template_status_update`

## Manutenção

- **Logs do app:** `sudo journalctl -u disparo -f`
- **Logs do PostgREST:** `sudo journalctl -u postgrest-disparo -f`
- **Logs do Postgres:** `sudo tail -f /var/log/postgresql/postgresql-16-main.log`
- **Logs nginx:** `sudo tail -f /var/log/nginx/disparo.access.log`
- **Reiniciar app:** `sudo systemctl restart disparo`
- **Atualizar código:** roda `deploy-app.sh` de novo
- **Backup DB:** `sudo -u postgres pg_dump disparo_db > backup-$(date +%Y%m%d).sql`

## Estrutura de arquivos no VPS

```
/var/www/disparo/                      # app
├── .next/standalone/server.js        # entrypoint
├── .next/static/                      # static assets
├── public/                            # public files
├── node_modules/                      # parte essencial vem no standalone
└── .env.production                    # secrets

/etc/postgrest/disparo.conf            # PostgREST config
/etc/nginx/sites-available/disparo     # nginx site
/etc/systemd/system/disparo.service
/etc/systemd/system/postgrest-disparo.service
```
