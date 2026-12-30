import { useEffect, useRef, useState, ReactNode } from 'react'
import { createRoot } from 'react-dom/client'
import {
  ArrowDownLeft,
  ArrowRight,
  ArrowUpRight,
  ArrowLeftRight,
  ChevronRight,
  CodeXml,
  Eye,
  EyeOff,
  FlaskConical,
  LayoutDashboard,
  LogOut,
  Plus,
  RefreshCw,
  X,
} from 'lucide-react'
import '@fontsource-variable/manrope/index.css'
import './style.css'
import { api, ApiError, Activity, Contact, message, money, Receipt, Wallet } from './api'
import { Avatar, CopyText, Details, pendingKey, Transfer } from './Transfer'

function Brand() {
  return (
    <span className="brand">
      <img src="/mark.svg" alt="" width="38" height="38" />
      PayFlow
    </span>
  )
}
function Waves() {
  return (
    <svg className="waves" viewBox="0 0 600 300" preserveAspectRatio="none" aria-hidden="true">
      {Array.from({ length: 48 }, (_, i) => (
        <path
          key={i}
          fill="none"
          stroke="currentColor"
          strokeWidth=".9"
          d={`M ${-110 + i * 8} 355 C 325 ${390 - i * 6} ${210 + i * 5} ${-160 + i * 12} 655 ${25 + i * 3}`}
        />
      ))}
    </svg>
  )
}
function Dialog({
  children,
  close,
  locked,
}: {
  children: ReactNode
  close: () => void
  locked: boolean
}) {
  const ref = useRef<HTMLDialogElement>(null)
  useEffect(() => {
    ref.current?.showModal()
  }, [])
  return (
    <dialog
      ref={ref}
      aria-label="Operación de billetera"
      onCancel={(e) => {
        e.preventDefault()
        if (!locked) close()
      }}
    >
      <button className="close icon" disabled={locked} onClick={close} aria-label="Cerrar">
        <X size={20} />
      </button>
      {children}
    </dialog>
  )
}

function Login({ enter, notice }: { enter: () => Promise<void>; notice: string }) {
  const [register, setRegister] = useState(false)
  const [busy, setBusy] = useState(false)
  const [error, setError] = useState(notice)
  async function signIn(mode: string, data: object) {
    if (busy) return
    setBusy(true)
    setError('')
    try {
      await api('auth/' + mode, data)
      await enter()
    } catch (e) {
      setError(message(e))
    } finally {
      setBusy(false)
    }
  }
  return (
    <main className="login">
      <section className="poster">
        <Brand />
        <Waves />
        <div>
          <span className="tag">
            <FlaskConical size={15} /> Simulador en soles
          </span>
          <h1>
            Tu billetera.
            <br />
            <em>En modo prueba.</em>
          </h1>
          <p>Envía y recibe soles ficticios. Revisa cada operación con su comprobante.</p>
        </div>
        <a href="/docs/" target="_blank" rel="noreferrer">
          <CodeXml size={19} /> Explorar API <ArrowUpRight size={16} />
        </a>
      </section>
      <section className="loginForm">
        <form
          onSubmit={(e) => {
            e.preventDefault()
            void signIn(
              register ? 'register' : 'login',
              Object.fromEntries(new FormData(e.currentTarget)),
            )
          }}
        >
          <h2>{register ? 'Crea tu billetera' : 'Bienvenido a PayFlow'}</h2>
          <p>
            {register
              ? 'Recibe S/ 1,000 ficticios para empezar. Usa datos de prueba.'
              : 'Ingresa con tu alias o explora una cuenta de ejemplo.'}
          </p>
          {register && (
            <label>
              Nombre
              <input
                name="name"
                autoComplete="name"
                required
                minLength={2}
                maxLength={60}
                placeholder="Tu nombre"
              />
            </label>
          )}
          <label>
            Alias
            <input
              name="handle"
              autoCapitalize="none"
              autoComplete="username"
              required
              minLength={3}
              maxLength={24}
              pattern="[a-zA-Z][a-zA-Z0-9_]{2,23}"
              placeholder="ej. gian_01"
            />
          </label>
          {register && (
            <small>Empieza con una letra. Usa letras sin tilde, números o guion bajo.</small>
          )}
          <label>
            Contraseña
            <input
              type="password"
              name="password"
              required
              minLength={10}
              maxLength={72}
              autoComplete={register ? 'new-password' : 'current-password'}
              placeholder="Mínimo 10 caracteres"
            />
          </label>
          {error && <p role="alert">{error}</p>}
          <button className="primary" disabled={busy}>
            {register ? 'Crear billetera' : 'Iniciar sesión'}
            <ArrowRight size={19} />
          </button>
          <button
            className="plain"
            type="button"
            disabled={busy}
            onClick={() => {
              setRegister(!register)
              setError('')
            }}
          >
            {register ? 'Ya tengo cuenta' : 'Crear una cuenta de prueba'}
          </button>
          <div className="or">o</div>
          <button className="demo" type="button" disabled={busy} onClick={() => signIn('demo', {})}>
            <FlaskConical size={18} />
            Entrar a la demo
          </button>
        </form>
      </section>
    </main>
  )
}

type Modal =
  | { mode: 'send'; person?: Contact }
  | { mode: 'receive' }
  | { mode: 'receipt'; item: Receipt; fresh?: boolean }
function App() {
  const [wallet, setWallet] = useState<Wallet | null>(null)
  const [loading, setLoading] = useState(true)
  const [notice, setNotice] = useState('')
  const [hidden, setHidden] = useState(false)
  const [full, setFull] = useState(false)
  const [modal, setModal] = useState<Modal | null>(null)
  const [locked, setLocked] = useState(false)
  const [refreshing, setRefreshing] = useState(false)
  const epoch = useRef(0)
  function leave(text = '') {
    epoch.current++
    setWallet(null)
    setNotice(text)
    setModal(null)
    setHidden(false)
    setFull(false)
    setRefreshing(false)
  }
  function failed(error: unknown) {
    if (error instanceof ApiError && error.status === 401) leave(message(error))
    else setNotice(message(error))
  }
  async function load(initial = false) {
    const index = ++epoch.current
    setRefreshing(true)
    try {
      const data = await api<Wallet>('wallet')
      if (index !== epoch.current) return
      setWallet(data)
      setNotice('')
      if (initial && sessionStorage.getItem(pendingKey(data.owner.handle)))
        setModal({ mode: 'send' })
    } catch (e) {
      if (index === epoch.current && !(initial && e instanceof ApiError && e.status === 401))
        failed(e)
    } finally {
      if (index === epoch.current) {
        setLoading(false)
        setRefreshing(false)
      }
    }
  }
  useEffect(() => {
    void load(true)
  }, [])
  if (loading)
    return (
      <div className="loader">
        <Brand />
      </div>
    )
  if (!wallet) return <Login notice={notice} enter={() => load(true)} />
  const { owner, contacts, activity } = wallet
  const send = (person?: Contact) => setModal({ mode: 'send', person })
  const logout = async () => {
    try {
      await api('auth/logout', {})
      leave()
    } catch (e) {
      failed(e)
    }
  }
  async function older() {
    if (!wallet || refreshing || !activity.next) return
    const index = ++epoch.current
    setRefreshing(true)
    try {
      const page = await api<Activity>('activity?before=' + activity.next)
      if (index === epoch.current)
        setWallet({
          ...wallet,
          activity: { items: [...activity.items, ...page.items], next: page.next },
        })
    } catch (e) {
      failed(e)
    } finally {
      if (index === epoch.current) setRefreshing(false)
    }
  }
  return (
    <>
      <header>
        <nav>
          <Brand />
          <div className="tabs">
            <button className={!full ? 'active' : ''} onClick={() => setFull(false)}>
              <LayoutDashboard size={17} />
              Mi billetera
            </button>
            <button className={full ? 'active' : ''} onClick={() => setFull(true)}>
              <ArrowLeftRight size={17} />
              Movimientos
            </button>
          </div>
          <a className="docs" href="/docs/" target="_blank" rel="noreferrer">
            <CodeXml size={18} /> API
          </a>
          <Avatar user={owner} />
          <button
            className="icon"
            onClick={logout}
            aria-label="Cerrar sesión"
            title="Cerrar sesión"
          >
            <LogOut size={18} />
          </button>
        </nav>
      </header>
      <main className="dashboard">
        <div className="welcome">
          <h1>{full ? 'Movimientos' : 'Hola, ' + owner.name.split(' ')[0]}</h1>
          <span className="tag">
            <FlaskConical size={15} />
            Dinero ficticio
          </span>
          <button
            className="icon"
            aria-label="Actualizar"
            title="Actualizar"
            disabled={refreshing}
            onClick={() => load()}
          >
            <RefreshCw size={18} />
          </button>
        </div>
        {notice && <p role="alert">{notice}</p>}
        {!full && (
          <section className="top">
            <div className="balance">
              <Waves />
              <div className="row">
                Saldo disponible{' '}
                <button
                  aria-label={hidden ? 'Mostrar saldo' : 'Ocultar saldo'}
                  onClick={() => setHidden(!hidden)}
                >
                  <span>{hidden ? <EyeOff size={19} /> : <Eye size={19} />}</span>
                </button>
                <small>PEN</small>
              </div>
              <strong data-testid="balance">
                {hidden ? 'S/ ••••••' : money(wallet.balanceCents)}
              </strong>
              <div className="actions">
                <button onClick={() => send()}>
                  <ArrowUpRight size={20} />
                  Enviar dinero
                </button>
                <button onClick={() => setModal({ mode: 'receive' })}>
                  <ArrowDownLeft size={20} />
                  Recibir
                </button>
              </div>
            </div>
            <div className="panel quick">
              <div className="row">
                <h2>Envío rápido</h2>
                <button className="icon" aria-label="Otro destinatario" onClick={() => send()}>
                  <Plus size={19} />
                </button>
              </div>
              <p>Elige un contacto de prueba</p>
              <div className="contacts">
                {contacts.map((person) => (
                  <button key={person.handle} onClick={() => send(person)}>
                    <Avatar user={person} />
                    {person.name.split(' ')[0]}
                  </button>
                ))}
              </div>
            </div>
          </section>
        )}
        <section className="panel activity">
          <div className="row">
            <h2>{full ? 'Historial completo' : 'Últimos movimientos'}</h2>
            <button className="link" onClick={() => setFull(!full)}>
              {full ? 'Volver' : 'Ver todos'}
              <ChevronRight size={17} />
            </button>
          </div>
          {activity.items.slice(0, full ? undefined : 5).map((item) => {
            const sent = owner.handle === item.sender.handle
            const peer = sent ? item.recipient : item.sender
            return (
              <button
                className="entry"
                key={item.id}
                onClick={() => setModal({ mode: 'receipt', item })}
              >
                <span className={sent ? 'out' : 'in'}>
                  {sent ? <ArrowUpRight size={19} /> : <ArrowDownLeft size={19} />}
                </span>
                <span className="peer">
                  {peer.name}
                  <small>{item.note || (sent ? 'Envío' : 'Ingreso')}</small>
                </span>
                <span className="when">
                  {new Date(item.postedAt).toLocaleString('es-PE', {
                    timeZone: 'America/Lima',
                    day: 'numeric',
                    month: 'short',
                    hour: '2-digit',
                    minute: '2-digit',
                  })}
                </span>
                <span className={'value ' + (sent ? '' : 'positive')}>
                  {sent ? '− ' : '+ '}
                  {money(item.amountCents)}
                </span>
                <ChevronRight size={17} />
              </button>
            )
          })}
          {full && activity.next && (
            <button className="plain" onClick={older} disabled={refreshing}>
              Cargar anteriores
            </button>
          )}
        </section>
      </main>
      {modal && (
        <Dialog close={() => setModal(null)} locked={locked}>
          {modal.mode === 'send' ? (
            <Transfer
              wallet={wallet}
              initial={modal.person}
              finish={(item) => {
                setModal({ mode: 'receipt', item, fresh: true })
                void load()
              }}
              lock={setLocked}
              expire={() => leave('Tu sesión terminó. Vuelve a ingresar.')}
            />
          ) : modal.mode === 'receipt' ? (
            <Details
              item={modal.item}
              fresh={modal.fresh}
              owner={owner}
              close={() => setModal(null)}
            />
          ) : (
            <>
              <h2>Recibir dinero</h2>
              <p>Comparte tu alias con otra cuenta de PayFlow para recibir soles ficticios.</p>
              <div className="ticket">
                <h3>{owner.name}</h3>
                <code>@{owner.handle}</code>
                <CopyText value={owner.handle} />
              </div>
              <button className="primary" onClick={() => setModal(null)}>
                Listo
              </button>
            </>
          )}
        </Dialog>
      )}
    </>
  )
}
createRoot(document.getElementById('root')!).render(<App />)
