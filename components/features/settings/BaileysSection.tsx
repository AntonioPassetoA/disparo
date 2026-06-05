'use client'

import { useEffect, useRef, useState } from 'react'
import { toast } from 'sonner'
import { Loader2, Smartphone, AlertTriangle, X, LogOut } from 'lucide-react'

type Status = 'disconnected' | 'connecting' | 'qr' | 'connected'
interface BaileysState {
  status: Status
  qrDataUrl: string | null
  me: string | null
  lastError: string | null
}

const POLL_MS = 2000

export function BaileysSection() {
  const [state, setState] = useState<BaileysState>({
    status: 'disconnected',
    qrDataUrl: null,
    me: null,
    lastError: null,
  })
  const [showQrModal, setShowQrModal] = useState(false)
  const [startingPair, setStartingPair] = useState(false)
  const pollRef = useRef<ReturnType<typeof setInterval> | null>(null)

  async function fetchStatus() {
    try {
      const res = await fetch('/api/baileys/status', { cache: 'no-store' })
      if (!res.ok) return
      const next = (await res.json()) as BaileysState
      setState(next)
      // Auto-close modal once paired
      if (next.status === 'connected' && showQrModal) {
        setShowQrModal(false)
        toast.success('WhatsApp conectado!')
      }
    } catch {
      // network blip — keep last state
    }
  }

  // Initial status load
  useEffect(() => {
    fetchStatus()
    // eslint-disable-next-line react-hooks/exhaustive-deps
  }, [])

  // Poll while modal is open or while connecting/qr is in progress
  useEffect(() => {
    const needsPolling = showQrModal || state.status === 'connecting' || state.status === 'qr'
    if (needsPolling && !pollRef.current) {
      pollRef.current = setInterval(fetchStatus, POLL_MS)
    }
    if (!needsPolling && pollRef.current) {
      clearInterval(pollRef.current)
      pollRef.current = null
    }
    return () => {
      if (pollRef.current) {
        clearInterval(pollRef.current)
        pollRef.current = null
      }
    }
    // eslint-disable-next-line react-hooks/exhaustive-deps
  }, [showQrModal, state.status])

  async function handleConnect() {
    setStartingPair(true)
    setShowQrModal(true)
    try {
      const res = await fetch('/api/baileys/start', { method: 'POST' })
      if (!res.ok) {
        const data = await res.json().catch(() => ({}))
        throw new Error(data.error || 'Falha ao iniciar')
      }
      const data = (await res.json()) as BaileysState
      setState(data)
    } catch (err) {
      toast.error(err instanceof Error ? err.message : 'Erro ao conectar')
      setShowQrModal(false)
    } finally {
      setStartingPair(false)
    }
  }

  async function handleDisconnect() {
    if (!confirm('Desconectar WhatsApp não-oficial? Você precisará escanear o QR de novo.')) return
    try {
      const res = await fetch('/api/baileys/disconnect', { method: 'POST' })
      if (!res.ok) throw new Error('Falha ao desconectar')
      toast.success('Desconectado')
      await fetchStatus()
    } catch (err) {
      toast.error(err instanceof Error ? err.message : 'Erro')
    }
  }

  return (
    <>
      <div className="glass-panel rounded-2xl p-8">
        <h3 className="text-lg font-semibold text-white mb-4 flex items-center gap-2">
          <span className="w-1 h-6 bg-emerald-500 rounded-full"></span>
          WhatsApp via QR Code (sem Meta)
        </h3>

        <div className="rounded-lg border border-amber-700/50 bg-amber-900/20 p-4 mb-6 flex gap-3">
          <AlertTriangle className="text-amber-400 flex-shrink-0 mt-0.5" size={18} />
          <div className="text-sm text-amber-100/90">
            Conexão não-oficial via WhatsApp Web (Baileys). <strong>Risco de ban</strong> se usado
            para disparos em massa. Recomendado apenas pra testes e pequenos volumes em números
            secundários.
          </div>
        </div>

        {state.status === 'connected' && state.me ? (
          <div className="flex items-center justify-between bg-emerald-900/20 border border-emerald-700/50 rounded-xl p-5">
            <div className="flex items-center gap-3">
              <Smartphone className="text-emerald-400" size={22} />
              <div>
                <div className="text-white font-medium">Conectado</div>
                <div className="text-sm text-gray-400">+{state.me}</div>
              </div>
            </div>
            <button
              onClick={handleDisconnect}
              className="px-4 py-2 rounded-lg bg-red-600/80 hover:bg-red-600 text-white text-sm font-medium flex items-center gap-2"
            >
              <LogOut size={16} /> Desconectar
            </button>
          </div>
        ) : (
          <button
            onClick={handleConnect}
            disabled={startingPair || state.status === 'connecting'}
            className="w-full px-6 py-3 rounded-xl bg-emerald-600 hover:bg-emerald-700 disabled:opacity-50 text-white font-semibold flex items-center justify-center gap-2"
          >
            {startingPair || state.status === 'connecting' ? (
              <>
                <Loader2 size={18} className="animate-spin" /> Iniciando...
              </>
            ) : (
              <>
                <Smartphone size={18} /> Conectar via QR Code
              </>
            )}
          </button>
        )}

        {state.lastError && state.status === 'disconnected' && (
          <p className="text-xs text-red-400 mt-3">Último erro: {state.lastError}</p>
        )}
      </div>

      {showQrModal && (
        <div className="fixed inset-0 bg-black/80 flex items-center justify-center z-50 p-4">
          <div className="bg-zinc-900 border border-zinc-700 rounded-2xl p-6 max-w-md w-full relative">
            <button
              onClick={() => setShowQrModal(false)}
              className="absolute top-4 right-4 text-gray-400 hover:text-white"
            >
              <X size={20} />
            </button>
            <h4 className="text-white font-semibold text-lg mb-4">Escaneie o QR Code</h4>
            <div className="text-sm text-gray-400 mb-4 space-y-1">
              <div>1. Abra o WhatsApp no celular</div>
              <div>2. Menu → Aparelhos conectados → Conectar um aparelho</div>
              <div>3. Aponte a câmera pro QR abaixo</div>
            </div>
            <div className="bg-white rounded-xl p-4 flex items-center justify-center min-h-[300px]">
              {state.qrDataUrl ? (
                /* eslint-disable-next-line @next/next/no-img-element */
                <img src={state.qrDataUrl} alt="QR Code" className="w-full max-w-[280px]" />
              ) : (
                <div className="flex flex-col items-center gap-2 text-gray-500">
                  <Loader2 size={32} className="animate-spin" />
                  <span className="text-sm">Gerando QR…</span>
                </div>
              )}
            </div>
            <div className="text-xs text-gray-500 mt-4 text-center">
              Status: <span className="text-gray-300">{state.status}</span>
              {state.status === 'qr' && ' — esperando você escanear'}
            </div>
          </div>
        </div>
      )}
    </>
  )
}
