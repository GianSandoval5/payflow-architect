export type Contact = { handle: string; name: string }
export type Receipt = {
  id: string
  sender: Contact
  recipient: Contact
  amountCents: number
  note: string
  postedAt: string
}
export type Activity = { items: Receipt[]; next: number | null }
export type Wallet = {
  owner: Contact
  balanceCents: number
  contacts: Contact[]
  activity: Activity
}
export type Order = { recipient: string; amountCents: number; note: string }
export const money = (cents: number) =>
  'S/ ' +
  (cents / 100).toLocaleString('en-US', { minimumFractionDigits: 2, maximumFractionDigits: 2 })
export function readAmount(text: string) {
  if (!/^\d{1,7}([.,]\d{1,2})?$/.test(text)) return 0
  const [whole, digits = ''] = text.split(/[.,]/)
  return Number(whole) * 100 + Number(digits.padEnd(2, '0'))
}
const errors: Record<string, string> = {
  INVALID_REGISTRATION: 'Revisa tu nombre, alias y contraseña.',
  HANDLE_TAKEN: 'El alias ya está en uso. Elige otro.',
  LOGIN_FAILED: 'El alias o la contraseña son incorrectos.',
  UNAUTHORIZED: 'Tu sesión terminó. Vuelve a ingresar.',
  INSUFFICIENT_FUNDS: 'Tu saldo es insuficiente para este envío.',
  UNKNOWN_RECIPIENT: 'No encontramos ese alias.',
  SELF_TRANSFER: 'Elige un alias distinto al tuyo.',
  ACCOUNT_CHANGED: 'La sesión cambió en otra pestaña. Actualiza la página antes de enviar.',
  KEY_CONFLICT: 'La clave ya se usó para otro envío. Revisa tus movimientos.',
  INVALID_PAYMENT: 'Revisa el alias, el monto y la nota.',
  RATE_LIMIT: 'Espera un minuto antes de volver a intentarlo.',
}
export class ApiError extends Error {
  constructor(
    public status: number,
    code: string,
  ) {
    super(
      errors[code] ||
        (status >= 500
          ? 'El servicio no está disponible.'
          : 'Revisa los datos e inténtalo de nuevo.'),
    )
  }
}
export async function api<T>(
  path: string,
  data?: unknown,
  key?: string,
  owner?: string,
): Promise<T> {
  const response = await fetch('/api/' + path, {
    method: data === undefined ? 'GET' : 'POST',
    headers: {
      'Content-Type': 'application/json',
      ...(key ? { 'Idempotency-Key': key } : {}),
      ...(owner ? { 'X-Wallet-Handle': owner } : {}),
    },
    body: JSON.stringify(data),
    signal: AbortSignal.timeout(15000),
  })
  if (response.status === 204) return undefined as T
  const result = await response.json()
  if (!response.ok) throw new ApiError(response.status, result.error)
  return result as T
}
export function message(e: unknown) {
  return e instanceof ApiError ? e.message : 'Revisa la conexión y vuelve a intentarlo.'
}
