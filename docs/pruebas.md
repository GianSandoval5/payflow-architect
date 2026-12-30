# Verificación de PayFlow

## Prueba rápida desde el navegador

En la raíz del proyecto, ejecuta `docker compose up -d --build --wait`. Abre [la billetera](http://localhost:8080), entra a la demo y envía S/ 27.60 a Diego. Debe quedar S/ 1,200.00. Abre el primer movimiento y verifica el número de operación. Cierra sesión antes de iniciar otra demo.

Para repetir desde Postman, importa [la colección](PayFlow.postman_collection.json) y ejecuta sus nueve pasos en orden con las cookies habilitadas. La colección genera una clave nueva al iniciar y la reutiliza para comprobar el reintento y el conflicto. También se puede ejecutar con Newman desde una terminal en la raíz.

```bash
npx --yes newman@6 run docs/PayFlow.postman_collection.json --bail
```

## Qué se comprueba

| Prueba | Resultado esperado |
| --- | --- |
| [JUnit](../ledger/src/test/java/pe/payflow/ledger/PaymentTest.java) | Cuatro casos de normalización, límites, tipos y campos no permitidos |
| [API](../tests/api.py) | Nueve casos, incluidos autenticación, cambio de sesión en otra pestaña y comprobante privado |
| 24 reintentos simultáneos por S/ 1,000 | Un alta, 23 respuestas con el mismo comprobante y saldo final del emisor de S/ 0 |
| 24 envíos diferentes por S/ 300 con S/ 1,000 disponibles | Tres aceptados, 21 rechazados y S/ 100 restantes |
| 32 envíos cruzados | Ambos saldos vuelven a S/ 1,000. Las dos páginas contienen 33 identificadores distintos, incluida la apertura |
| [Carga](../tests/load.py) | 20 clientes concurrentes, 1,000 solicitudes de S/ 1 y 200 claves. Se esperan 200 altas y 800 reintentos |
| [Reversión](../tests/rollback.sql) | Error deliberado antes de confirmar. Se restauran los dos saldos, desaparece el asiento y una sesión vencida queda rechazada |
| [Conciliación](../tests/reconcile.sql) | Dos partidas opuestas por movimiento, saldos reconstruibles y suma global cero incluyendo el fondo |
| [Chromium](../tests/browser.py) | Registro, ingreso, envío, recarga tras pérdida de respuesta, consulta del comprobante y Swagger UI |

El tiempo p95 que imprime la prueba de carga depende de la máquina y del entorno. La prueba aprueba por integridad y conteo de las operaciones. Las pruebas HTTP escriben datos de ejemplo en el volumen local. Evita ejecutar varias copias a la vez para respetar el límite de 30 solicitudes de autenticación por minuto y por IP.

## Ejecución local de las pruebas

Con los contenedores activos, abre una segunda terminal en la carpeta raíz. Python 3.10 o posterior es suficiente para la API y la prueba de carga. Si arrancaste el proyecto en un puerto alternativo, ejecuta antes `export PAYFLOW_PORT=8090`.

```bash
python3 tests/api.py
python3 tests/load.py
docker compose exec -T db psql -U postgres -d payflow < tests/rollback.sql
docker compose exec -T db psql -U postgres -d payflow < tests/reconcile.sql
```

Desde la misma carpeta, puedes instalar Chromium en un entorno virtual dedicado. La prueba de escritorio interrumpe la respuesta **después** de que la API devuelva 201. Playwright recarga la pestaña y verifica que el comprobante recuperado coincida con el observado antes del corte. La prueba móvil utiliza un viewport de 390 × 844 en Chromium.

```bash
python3 -m venv .venv
source .venv/bin/activate
python -m pip install playwright==1.56.0
python -m playwright install --only-shell chromium
python tests/browser.py
deactivate
```

Para la prueba de persistencia, ejecuta en la raíz los siguientes comandos y compara el número de transferencias conciliadas antes y después del reinicio.

```bash
docker compose down
docker compose up -d --no-build --wait
docker compose exec -T db psql -U postgres -d payflow < tests/reconcile.sql
```

## Diagnóstico

- Si la primera compilación se interrumpe durante una descarga, revisa el acceso desde Docker a Docker Hub, Maven Central y npm. Repite `docker compose up -d --build --wait`.
- Si la API tarda en iniciar, consulta `docker compose ps` y `docker compose logs --tail=100 db users ledger gateway`.
- Las variables opcionales `DB_ADMIN_PASSWORD`, `USERS_PASSWORD` y `LEDGER_PASSWORD` configuran una base nueva. Cambiarlas después de crear el volumen requiere actualizar también los roles de PostgreSQL.
- La sesión de la demo dura dos horas. Para conservar acceso a una misma cuenta después de cerrar sesión, registra una cuenta con alias y contraseña de prueba.
