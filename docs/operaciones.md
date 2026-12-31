# Operación local y análisis de riesgo

## Modo ampliado

Desde una terminal en la raíz del repositorio ejecuta los siguientes comandos con Docker Desktop y OpenSSL disponibles.

```bash
sh scripts/plus.sh
sh scripts/plus.sh keys
```

La primera ejecución crea `.payflow.env` con permisos privados y tres valores aleatorios. El segundo comando muestra las dos claves de acceso en tu terminal. Mantén ese archivo fuera de Git y de las capturas de pantalla. Si tienes una base previa con contraseña personalizada conserva las variables de tu `.env`. La migración conserva los saldos y agrega tablas para los eventos y el historial de decisiones.

| Servicio | Dirección local | Para qué sirve |
| --- | --- | --- |
| Billetera | [localhost:8080](http://localhost:8080) | Enviar soles ficticios |
| Panel de riesgo | [localhost:8090](http://localhost:8090) | Entrar con RISK_TOKEN, revisar alertas y exportar CSV |
| Grafana | [localhost:3000/d/payflow](http://localhost:3000/d/payflow) | Entrar con admin y GRAFANA_PASSWORD |
| Prometheus | [localhost:9090/alerts](http://localhost:9090/alerts) | Ver el estado de las tres reglas |
| Jaeger | [localhost:16686](http://localhost:16686) | Buscar payflow-risk y seguir el evento entre publicación y evaluación |

**Ejemplo.** Crea una cuenta, envía S/ 510 a Diego y luego haz cuatro envíos de S/ 1 en menos de un minuto. Pulsa **Actualizar** en el panel. La primera operación activa la regla de monto y la quinta activa la regla de frecuencia. Usa **Escalar** o **Descartar** para guardar una decisión final. **Imprimir** permite guardar el listado visible en PDF desde el navegador. **Exportar CSV** incluye todo el historial de alertas.

![Panel de alertas de PayFlow con datos de prueba](riesgo.png)

## Arquitectura de eventos

```mermaid
flowchart TD
    L["Quarkus"] -->|Una transacción| D[("Diario y eventos pendientes")]
    P["Publicador Python"] -->|Lee pendientes| D
    P -->|Identificador de operación| K["Kafka"]
    K --> C["Consumidor Python"]
    C -->|Evaluación única| R[("Controles de riesgo")]
    R --> A["FastAPI y panel de revisión"]
    P -.->|OpenTelemetry| J["Jaeger"]
    C -.->|OpenTelemetry| J
```

El trigger de PostgreSQL encola el evento en la misma transacción que el asiento. Se incorporan también los envíos históricos de cuentas personales y demo. Se excluyen las emisiones y los abonos de contactos simulados. El publicador usa lotes de hasta 100 eventos y confirma la entrega al broker. Solo viajan UUID de operación, UUID de cuenta como clave de partición y contexto de traza. Los nombres, las notas y las cookies permanecen fuera de Kafka.

El consumidor calcula la frecuencia usando la fecha del evento y el orden de los asientos. La clave primaria del control evita procesar dos veces una operación. El consumidor confirma el offset después del commit. Si un mensaje publicado sigue sin evaluación tras 60 segundos, el publicador lo vuelve a intentar. Este diseño admite entregas repetidas. El análisis se realiza después del pago y las reglas son heurísticas de demostración.

El panel utiliza una clave de operador compartida en memoria y registra la decisión y la fecha. No distingue operadores ni envía notificaciones a terceros. El entorno se limita al equipo local o a un namespace de laboratorio de confianza.

## Prueba de interrupción

Con el modo ampliado activo usa una terminal en la raíz del proyecto.

```bash
sh scripts/plus.sh stop kafka
```

Realiza otro pago. El saldo y el comprobante deben estar disponibles. Las operaciones pendientes se pueden consultar en el panel. Desde la misma terminal reinicia Kafka.

```bash
sh scripts/plus.sh start kafka
```

Al recuperarse el broker, actualiza el panel y comprueba que la cola quede en cero. Las alertas de Prometheus vigilan una espera superior a 90 segundos sostenida durante 30 segundos, un servicio sin métricas durante un minuto y errores 5xx repetidos. El tablero de Grafana incluye saldos de la cola, latencia p95, solicitudes, mensajes y fallos. Jaeger conserva trazas temporales del procesamiento asíncrono.

| Acción desde la raíz | Comando |
| --- | --- |
| Revisar servicios | `sh scripts/plus.sh ps -a` |
| Ver registros | `sh scripts/plus.sh logs --tail=80 risk kafka migrate` |
| Detener el modo ampliado conservando la base | `sh scripts/plus.sh down` |
| Reiniciar sin recompilar | `sh scripts/plus.sh up -d --no-build --wait` |
| Volver al modo básico | `sh scripts/plus.sh down && docker compose up -d --no-build --wait` |

El volumen de PostgreSQL conserva las operaciones, decisiones y eventos. Kafka funciona con un solo broker. La telemetría y los datos del broker pueden perderse al recrear contenedores. Si vuelves al modo básico, los eventos nuevos quedan pendientes hasta volver a levantar el modo ampliado.
