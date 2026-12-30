import { useState } from 'react'
import { ArrowUpRight, Check, ChevronRight, Copy } from 'lucide-react'
import { api, ApiError, Contact, money, message, Order, readAmount, Receipt, Wallet } from './api'

export function Avatar({ user }: { user: Contact }) {
  const initials = user.name
    .split(/\s+/)
    .slice(0, 2)
    .map((part) => part[0])
    .join('')
  return (
    <span aria-hidden="true" className={'avatar tint' + (user.handle.charCodeAt(0) % 5)}>
      {initials}
    </span>
  )
}

export function CopyText({ value }: { value: string }) {
  const [result, setResult] = useState('')
  return (
    <button
      className="copy"
      onClick={async () => {
        try {
          await navigator.clipboard.writeText(value)
          setResult('Copiado')
        } catch {
          setResult('Selecciona el texto para copiarlo')
        }
      }}
    >
      <Copy size={16} />
      {result || 'Copiar'}
    </button>
  )
}

export function Details({
  item,
  owner,
  fresh = false,
  close,
}: {
  item: Receipt
  owner: Contact
  fresh?: boolean
  close: () => void
}) {
  const sent = owner.handle === item.sender.handle
  const peer = sent ? item.recipient : item.sender
  return (
    <>
      <div className="center">
        <span className="verified">
          <Check size={28} />
        </span>
        <h2>{fresh ? 'Envío confirmado' : 'Comprobante'}</h2>
        <strong className="amount">{money(item.amountCents)}</strong>
        <p>
          {sent ? 'Para' : 'De'} {peer.name} · @{peer.handle}
        </p>
      </div>
      <div className="ticket">
        <p>
          {new Date(item.postedAt).toLocaleString('es-PE', { timeZone: 'America/Lima' })} · Lima
        </p>
        {item.note && <p>{item.note}</p>}
        <small>Número de operación</small>
        <code>{item.id}</code>
        <CopyText value={item.id} />
      </div>
      <button className="primary" onClick={close}>
        Listo
      </button>
    </>
  )
}

type Pending = { person: Contact; order: Order; key: string }
export const pendingKey = (alias: string) => 'payflow-pending-' + alias

export function Transfer({
  wallet,
  initial,
  finish,
  lock,
  expire,
}: {
  wallet: Wallet
  initial?: Contact
  finish: (receipt: Receipt) => void
  lock: (v: boolean) => void
  expire: () => void
}) {
  const storageKey = pendingKey(wallet.owner.handle)
  const [review, setReview] = useState<Pending | null>(() =>
    JSON.parse(sessionStorage.getItem(storageKey) || 'null'),
  )
  const [uncertain, setUncertain] = useState(Boolean(review))
  const [alias, setAlias] = useState(initial?.handle || '')
  const [amount, setAmount] = useState('')
  const [note, setNote] = useState('')
  const [busy, setBusy] = useState(false)
  const [error, setError] = useState('')
  async function submit() {
    if (busy) return
    setError('')
    setBusy(true)
    lock(true)
    try {
      if (review) {
        sessionStorage.setItem(storageKey, JSON.stringify(review))
        const receipt = await api<Receipt>(
          'transfers',
          review.order,
          review.key,
          wallet.owner.handle,
        )
        sessionStorage.removeItem(storageKey)
        finish(receipt)
      } else {
        const cents = readAmount(amount)
        const target = alias.trim().replace(/^@/, '').toLowerCase()
        if (!/^[a-z][a-z0-9_]{2,29}$/.test(target)) return setError('Escribe un alias válido.')
        if (wallet.owner.handle === target) return setError('Elige un alias distinto al tuyo.')
        if (cents < 1 || cents > 100000000)
          return setError('Usa un monto positivo con hasta dos decimales, máximo S/ 1,000,000.')
        if (cents > wallet.balanceCents) return setError('Saldo insuficiente. Revisa el monto.')
        const person = await api<Contact>('contacts/' + target)
        setReview({
          person,
          order: { recipient: target, amountCents: cents, note: note.trim() },
          key: crypto.randomUUID(),
        })
      }
    } catch (e) {
      if (e instanceof ApiError && e.status === 401) return expire()
      if (review && (!(e instanceof ApiError) || e.status >= 500)) {
        setUncertain(true)
      } else {
        sessionStorage.removeItem(storageKey)
        setUncertain(false)
        setReview(null)
        setError(message(e))
      }
    } finally {
      setBusy(false)
      lock(false)
    }
  }
  return (
    <form
      onSubmit={(event) => {
        event.preventDefault()
        void submit()
      }}
    >
      <h2>{review ? 'Confirma el envío' : 'Enviar dinero'}</h2>
      {review ? (
        <>
          <div className="center">
            <Avatar user={review.person} />
            <h3>{review.person.name}</h3>
            <span>@{review.person.handle}</span>
            <strong className="amount">{money(review.order.amountCents)}</strong>
            <p>{review.order.note}</p>
          </div>
          {uncertain && (
            <p role="alert">
              Envío pendiente de confirmar. Reintenta con la misma clave para consultar el resultado
              sin repetir el cargo.
            </p>
          )}
        </>
      ) : (
        <>
          <label>
            Alias del destinatario
            <input
              autoFocus
              value={alias}
              onChange={(e) => setAlias(e.target.value)}
              placeholder="@alias"
              required
              maxLength={31}
            />
          </label>
          <label>
            Monto en soles
            <input
              inputMode="decimal"
              value={amount}
              onChange={(e) => setAmount(e.target.value)}
              placeholder="0.00"
              required
            />
          </label>
          <small>Disponible · {money(wallet.balanceCents)}</small>
          <label>
            Nota (opcional)
            <input
              value={note}
              onChange={(e) => setNote(e.target.value)}
              placeholder="¿Para qué es el envío?"
              maxLength={100}
            />
          </label>
        </>
      )}
      {error && <p role="alert">{error}</p>}
      <button className="primary" disabled={busy}>
        {busy
          ? 'Procesando…'
          : uncertain
            ? 'Reintentar envío'
            : review
              ? 'Confirmar envío'
              : 'Revisar envío'}
        {review ? <ArrowUpRight size={19} /> : <ChevronRight size={19} />}
      </button>
      {review && !uncertain && (
        <button className="plain" disabled={busy} type="button" onClick={() => setReview(null)}>
          Editar datos
        </button>
      )}
    </form>
  )
}
