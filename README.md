# PayFlow Architect

[![PayFlow CI](https://github.com/GianSandoval5/payflow-architect/actions/workflows/check.yml/badge.svg)](https://github.com/GianSandoval5/payflow-architect/actions/workflows/check.yml)

Una billetera de prueba en soles peruanos. **Si la conexión se corta después del débito, el cliente puede recuperar el mismo comprobante sin pagar dos veces.** La demo incluye cuentas, transferencias por alias, saldos, comprobantes y un historial paginado.

[Arquitectura y decisiones](docs/arquitectura.md) · [Pruebas reproducibles](docs/pruebas.md) · [OpenAPI](web/public/openapi.yaml) · [Postman](docs/PayFlow.postman_collection.json) · [Vista móvil](docs/movil.png)

![Billetera de demostración con saldo, contactos y últimos movimientos](docs/billetera.png)

## Probar en una Mac o en Linux

Necesitas Git y Docker con Compose v2. Si usas Docker Desktop, ábrelo y espera a que esté en ejecución. La primera compilación descarga imágenes y dependencias. Puedes ejecutar los servicios sin instalar Java ni Node.js en tu equipo.

**Terminal nueva, desde tu carpeta de proyectos**

```bash
git clone https://github.com/GianSandoval5/payflow-architect.git
cd payflow-architect
docker compose up -d --build --wait
```

1. Abre [PayFlow](http://localhost:8080) y selecciona **Entrar a la demo**. El saldo inicial visible es S/ 1,227.60.
2. Elige **Diego**, escribe **27.60** y pulsa **Revisar envío**. Verifica el nombre Diego Ríos antes de confirmar.
3. Copia el número de operación. El saldo debe quedar en **S/ 1,200.00**. El movimiento más reciente abre el mismo comprobante.
4. Para probar dos usuarios, crea una cuenta en una ventana normal y otra en una ventana privada. Cada una recibe S/ 1,000 ficticios. En **Recibir**, copia el alias y úsalo en **Enviar dinero** desde la otra cuenta. Actualiza el saldo del receptor con el botón de recarga.

Usa siempre el mismo host para conservar la sesión. La [documentación interactiva](http://localhost:8080/docs/) y el [estado de los servicios](http://localhost:8080/api/health) se sirven por el mismo puerto. Si el 8080 está ocupado, ejecuta `PAYFLOW_PORT=8090 docker compose up -d --build --wait` y abre [el puerto alternativo](http://localhost:8090).

**Desde la raíz del repositorio**, usa el comando correspondiente a cada acción.

| Acción | Comando |
| --- | --- |
| Consultar el estado | `docker compose ps` |
| Seguir los registros | `docker compose logs -f --tail=80 gateway users ledger db` |
| Detener conservando cuentas y operaciones | `docker compose down` |
| Volver a ejecutar sin recompilar | `docker compose up -d --no-build` |
| Reconstruir tras modificar código | `docker compose up -d --build --wait` |

## Cómo se procesa un pago

```mermaid
flowchart TD
    B["Navegador · React y TypeScript"] --> G["Gateway · NestJS"]
    G -->|Sesiones| U["Usuarios · Spring Boot"]
    G -->|Pagos y consultas| L["Billetera · Quarkus"]
    U -->|Alta y sesión| D[("PostgreSQL 16")]
    L -->|Transacción atómica| D
```

| Parte | Responsabilidad | Punto de entrada |
| --- | --- | --- |
| Web | Validar importe, verificar destinatario y recuperar un envío pendiente tras recargar | [Transfer.tsx](web/src/Transfer.tsx) |
| Gateway | Servir React y Swagger, controlar las rutas y limitar solicitudes de autenticación | [main.ts](gateway/src/main.ts) |
| Usuarios · Java 21 | Registro, contraseña, sesiones, cuenta temporal y cierre de sesión | [AuthController.java](users/src/main/java/pe/payflow/users/AuthController.java) |
| Billetera · Java 21 | Consultar saldo e historial, procesar transferencias y restringir comprobantes a participantes | [LedgerResource.java](ledger/src/main/java/pe/payflow/ledger/LedgerResource.java) |
| PostgreSQL | Bloquear las dos billeteras en orden, comprobar saldo y registrar el débito y el abono juntos | [02-schema.sql](db/02-schema.sql) |

El cliente envía **céntimos enteros** y un UUID en `Idempotency-Key`. El servidor identifica al emisor mediante la sesión. Una clave confirmada con los mismos datos devuelve el comprobante original. Si se modifica el monto, el destinatario o la nota, responde con un conflicto.

## Verificar la implementación

Ejecuta las pruebas contra una instalación local de demostración. Crean cuentas y operaciones ficticias. Con los servicios activos y Python 3.10 o superior, abre otra terminal en la raíz del repositorio.

```bash
python3 tests/api.py
python3 tests/load.py
docker compose exec -T db psql -U postgres -d payflow < tests/rollback.sql
docker compose exec -T db psql -U postgres -d payflow < tests/reconcile.sql
```

La [guía de pruebas](docs/pruebas.md) cubre los reintentos concurrentes, el sobregiro, el corte de conexión, el reinicio y la conciliación. [GitHub Actions](.github/workflows/check.yml) compila y verifica la aplicación desde cero.

## Alcance de la primera entrega

El proyecto funciona en local con dinero ficticio. Los cuatro contactos de ejemplo reciben transferencias y carecen de acceso interactivo. La cuenta demo dura una sesión y su historial se conserva en el volumen de prueba. Usa datos inventados y una contraseña exclusiva para el simulador.

La siguiente entrega prevista es un cliente Flutter con pagos QR. El análisis de fraude, la mensajería, la aplicación administrativa y el despliegue en Azure quedan para etapas posteriores. La web actual es la billetera del usuario. El proyecto carece de conexión a bancos y pasarelas de pago.

## Autor

**Gian Sandoval** · [LinkedIn](https://linkedin.com/in/giansandoval) · [GitHub](https://github.com/GianSandoval5) · [Portafolio](https://giansandoval.com)
