# Decisiones de arquitectura

## Contexto y contenedores

Una persona envía soles de prueba a otra usando un alias. La persona que recibe puede consultar el abono y el identificador de la misma operación. El límite del sistema es la instalación local de PayFlow. La emisión ficticia y los contactos de demostración pertenecen al simulador.

El [diagrama de contenedores](../README.md#cómo-se-procesa-un-pago) muestra las tres aplicaciones y la base de datos. Solo se publica el puerto del gateway en la interfaz local. La web compilada y Swagger UI se distribuyen desde ese contenedor.

## Si se pierde la respuesta

```mermaid
sequenceDiagram
    participant W as Web
    participant G as Gateway
    participant L as Billetera
    participant D as PostgreSQL
    W->>G: Enviar con clave K
    G->>L: Sesión, K e importe
    L->>D: Validar, bloquear y registrar
    D-->>L: Confirmado con identificador T
    L-->>G: 201 y comprobante T
    G--xW: Se pierde la respuesta
    W->>G: Reintentar con K y los mismos datos
    G->>L: Repetir la solicitud
    L->>D: Buscar K para el mismo emisor
    D-->>L: Operación existente T
    L-->>G: 200 y comprobante T
    G-->>W: Mostrar T
```

### ADR 01 · Un límite transaccional en PostgreSQL

El servicio de usuarios gestiona las credenciales y sesiones. El de billetera procesa transferencias. Usan roles distintos sobre una instancia compartida. La apertura de cuenta y la emisión inicial ocurren juntas. Los roles de aplicación carecen de permiso para modificar directamente el diario y el saldo.

La función `send_money` valida la sesión y resuelve ambas cuentas. Bloquea las filas por UUID ascendente, comprueba la clave, vuelve a leer el saldo y escribe el asiento. PostgreSQL ejecuta la actualización de ambos saldos en el mismo comando. Si una operación falla, se revierte el conjunto. El orden fijo evita que dos pagos en sentidos opuestos adquieran las mismas filas en orden inverso.

**Coste.** Una cuenta muy activa serializa los envíos que compiten por su saldo. El esquema compartido también exige coordinar las migraciones de ambos servicios. Los archivos de inicialización de Docker se aplican solo sobre un volumen nuevo. Para evolucionar una instalación con datos habría que introducir migraciones versionadas.

### ADR 02 · Diario y partida doble

Cada fila de `journal` contiene emisor, receptor, importe y una referencia única. La vista `postings` genera las dos partidas con signos opuestos. `wallets.balance` almacena el saldo para lectura rápida. La [conciliación](../tests/reconcile.sql) compara el saldo guardado con la suma del diario y exige dos partidas por movimiento y suma global cero.

Al abrir una cuenta, el fondo de simulación transfiere 100,000 céntimos. Es la única cuenta que puede mantener saldo negativo. Los clientes no pueden enviarle dinero. Los movimientos extra de la demo también pasan por el diario.

### ADR 03 · Reintento de una operación confirmada

La restricción única es `(sender, request_key)`. La clave queda vinculada a la primera operación confirmada. Los rechazos previos a la escritura, por ejemplo por falta de fondos, no reservan la clave. Si el usuario cambia de intención se genera otra clave. El cliente conserva los datos pendientes en `sessionStorage` de esa pestaña y vuelve a enviarlos tras una respuesta incierta. Al cerrar la pestaña puede perderse esta recuperación. El historial permite revisar manualmente la operación.

| Situación | Respuesta |
| --- | --- |
| Primer envío válido | 201 y un comprobante |
| Reintento idéntico | 200, mismo identificador e `Idempotency-Replayed: true` |
| Misma clave y otros datos válidos | 409 · KEY_CONFLICT |
| Fondos insuficientes | 409 · INSUFFICIENT_FUNDS |
| Cuenta diferente a la que confirmó en la web | 409 · ACCOUNT_CHANGED |
| Origen y destino iguales | 422 · SELF_TRANSFER |
| Operación ajena | 404 · NOT_FOUND |

### ADR 04 · Identidad y alcance local

Spring Boot aplica BCrypt a la contraseña y genera un identificador de sesión aleatorio. PostgreSQL conserva su resumen y la expiración. La cookie `pf` dura dos horas, usa `HttpOnly` y `SameSite=Strict`, y se limita a `/api`. El cierre de sesión revoca la credencial en el servidor. El gateway revisa el origen de los POST del navegador y admite JSON. La cabecera opcional `X-Wallet-Handle` sirve para detectar una sesión cambiada en otra pestaña. El emisor siempre se obtiene de la sesión.

La demostración emplea HTTP local, contraseñas de base de datos de ejemplo y una cuota de autenticación en memoria. Antes de plantear un entorno público habría que separar secretos y entornos, usar HTTPS y cookies seguras, revisar permisos y retención, validar recuperación de respaldos y someter todo el sistema a una revisión de seguridad. Las cuentas de prueba y la emisión automática están pensadas para uso local.

### ADR 05 · Eventos y riesgo

El modo ampliado usa un [outbox transaccional](../ops/chart/files/migrate.sql), Kafka y un consumidor idempotente. El registro del evento forma parte del commit de PostgreSQL. El publicador puede repetir mensajes. La base vincula cada evaluación a un identificador único. La [guía de operación](operaciones.md) explica el flujo, los límites de las reglas, la gestión de alertas y la recuperación.

### ADR 06 · Clientes y despliegue

El [cliente Flutter](movil.md) comparte la API del navegador. La lectura de QR no inicia un pago por sí sola. La sesión se mantiene en memoria y el envío pendiente se conserva en el almacén seguro del dispositivo. Se pide autorización biométrica al habilitar la función y al confirmar una operación en esa sesión.

El [chart de Helm](azure.md) mantiene los servicios dentro del clúster y reutiliza el esquema y las reglas del modo ampliado. El flujo de Azure separa el plan de infraestructura de la publicación de imágenes. Las pruebas automáticas operan con un proveedor simulado y un clúster temporal.
