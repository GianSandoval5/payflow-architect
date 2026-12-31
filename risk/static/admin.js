let key = ''
const el = (id) => document.getElementById(id)
const labels = {
  HIGH_AMOUNT: 'Monto alto',
  VELOCITY: 'Frecuencia alta',
  dismissed: 'Descartada',
  escalated: 'Escalada',
}
function node(tag, text, parent) {
  const n = document.createElement(tag)
  n.textContent = text
  parent.append(n)
  return n
}
async function request(path, body) {
  const res = await fetch('/api/' + path, {
    method: body ? 'POST' : 'GET',
    headers: { Authorization: 'Bearer ' + key, 'Content-Type': 'application/json' },
    body: JSON.stringify(body),
  })
  if (!res.ok)
    throw Error(
      res.status === 401
        ? 'Clave incorrecta'
        : res.status === 409
          ? 'La alerta ya fue revisada. Actualiza el panel.'
          : 'No se pudo consultar el servicio',
    )
  return res
}
function action(fn) {
  return async (event) => {
    event.preventDefault()
    el('message').textContent = ''
    try {
      await fn()
    } catch (e) {
      el('message').textContent = e.message
    }
  }
}
async function load() {
  const { totals, alerts } = await (await request('alerts')).json()
  el('login').hidden = true
  el('console').hidden = false
  el('summary').replaceChildren()
  for (const [label, value] of [
    ['Analizadas', totals.checked],
    ['Por analizar', totals.pending],
    ['Alertas abiertas', totals.open],
  ]) {
    const box = node('article', label, el('summary'))
    node('b', value, box)
  }
  el('empty').hidden = alerts.length > 0
  el('list').replaceChildren()
  alerts.forEach((a) => {
    const row = node('article', '', el('list'))
    row.className = 'row'
    const info = node('div', '', row)
    node(
      'strong',
      'S/ ' + (a.cents / 100).toFixed(2) + ' · ' + a.reasons.map((r) => labels[r]).join(' y '),
      info,
    )
    node(
      'small',
      new Date(a.happened).toLocaleString('es-PE', { timeZone: 'America/Lima' }) + ' · Lima',
      info,
    )
    node('code', a.id, info)
    if (a.decision) node('span', labels[a.decision], row)
    else {
      const actions = node('div', '', row)
      actions.className = 'actions'
      for (const [decision, label] of [
        ['dismissed', 'Descartar'],
        ['escalated', 'Escalar'],
      ]) {
        node('button', label, actions).onclick = action(async () => {
          if (!confirm('¿' + label + ' la alerta? Esta decisión queda registrada.')) return
          await request('alerts/' + a.id, { decision })
          await load()
        })
      }
    }
  })
}
el('login').onsubmit = action(async () => {
  key = el('key').value
  el('key').value = ''
  await load()
})
el('refresh').onclick = action(load)
el('exit').onclick = () => {
  key = ''
  location.reload()
}
el('print').onclick = () => window.print()
el('csv').onclick = action(async () => {
  const link = document.createElement('a')
  link.href = URL.createObjectURL(await (await request('report.csv')).blob())
  link.download = 'alertas.csv'
  link.click()
  setTimeout(() => URL.revokeObjectURL(link.href), 1000)
})
