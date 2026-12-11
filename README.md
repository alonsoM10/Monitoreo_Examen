# Andys Motors: plan de observabilidad frente al incidente INC-2026-1114

**ADY1103 Monitoreo y Observabilidad · Evaluación Final Transversal**
Alonso Mieres Fuentes · Profesor: Andrés Sánchez Ossandón

## Declaración de uso de Inteligencia Artificial

**Herramienta utilizada:** Claude (Anthropic), mediante Claude Code.

**En qué se usó:**

| Uso | Alcance |
|---|---|
| Redacción de este documento | Estructura de las secciones y redacción de los textos explicativos |
| Revisión de la configuración | Lectura y verificación de los archivos de Terraform, Prometheus, Grafana y CloudWatch Agent |
| Apoyo durante la simulación | Cálculo de la línea de tiempo del incidente en hora local y guía de qué capturar en cada minuto |
| Edición de las evidencias en video | Corte de los tres clips con `ffmpeg`, incrustado de títulos y de la marca de hora real |

**Qué no se delegó:** el diseño de los tres dashboards y sus paneles, la definición de los umbrales, la ejecución de la simulación, la toma de las capturas y la defensa oral.

**Ejemplos de prompts utilizados:**

- "Revisa el estado del proyecto y dime qué evidencias faltan según la pauta."
- "Calcula en qué minuto real cae cada falla de la simulación a velocidad 12."
- "Corta tres clips del video, uno por dashboard, con título y la hora real incrustada."

---

## 1. Introducción

Andys Motors vende vehículos nuevos y usados a través de **cinco sucursales**: Providencia, Concepción, Santiago Centro, Maipú y Viña del Mar.

Su sitio web **no vende**. Cumple tres funciones: mostrar el catálogo, recibir solicitudes de contacto y **agendar visitas a la sucursal**. La venta la cierra después un ejecutivo en el **CRM**, y el pago se procesa en la plataforma de **Pagos**, que depende de un **proveedor externo** (`gateway`).

Esa separación es la clave del caso: una falla en la agenda **no produce un error visible en ninguna parte**. El cliente recibe su confirmación, el servidor responde correctamente y los indicadores técnicos permanecen en verde. El daño aparece recién el día de la visita, cuando el cliente llega a la sucursal y no existe la cita.

Las plataformas monitoreadas son seis: `web`, `stock`, `agenda`, `crm`, `pagos` y `gateway`, todas detrás de un balanceador HAProxy.

> **Por completar:** resumen de lo construido en EP1 a EP4, para enlazar esta evaluación con el trabajo previo del semestre.

## 2. Planteamiento del problema

### 2.1 El incidente

| Campo | Valor |
|---|---|
| Incidente | INC-2026-1114 "Sábado de agendas fantasma", Nivel 1 |
| Fecha y ventana | Sábado 14-11-2026, 10:12 a 14:50 (4 h 38 min) |
| Detección | 13:20, por un reclamo de la sucursal Maipú. **0 alertas automáticas** |
| MTTD / MTTA / MTTR | 3 h 08 min / 15 min / 4 h 38 min |
| Impacto | 486 agendamientos perdidos, 163 oportunidades sin cliente, 229 de 412 pagos fallidos |
| Pérdida directa | **CLP 154.843.440** (≈ USD 162.993) |

Fallas encadenadas reproducidas con `simular_incidente.py`:

| Escenario | Qué pasa | Señal técnica | Señal de negocio |
|---|---|---|---|
| `agenda_silenciosa` | Agenda responde 201 sin guardar | Ninguna | Confirmados plano, solicitados sube |
| `db_lenta` | +300 a 900 ms por consulta | Sube p95 de stock, agenda, crm y pagos | Menos transacciones por minuto |
| `gateway_lento` | Proveedor de 250 ms a 3-8 s | Sube p95 de dependencia `gateway-externo` | Menos pagos por minuto |
| `crm_huerfano` | Oportunidades sin cliente | Ninguna | Vinculadas deja de seguir a creadas |
| `gateway_rechazos` | ~45% de rechazos (normal 4%) | Más 402 en pagos | Pagos rechazados se disparan |

### 2.2 Niveles de servicio afectados

| SLI | SLO | SLA | Observado (10:00-15:00) | Resultado |
|---|---|---|---|---|
| Disponibilidad técnica (no-5xx) | ≥ 99,5% | ≥ 99,0% | 98,6% (Pagos 85,9%) | Incumple SLA |
| Latencia p95 sitio web | ≤ 2 s | ≤ 3 s | 1,9 s | Al límite |
| Latencia p95 Pagos | ≤ 2 s | ≤ 3 s | 7,4 s | Incumple SLA |
| Éxito de negocio Agenda | ≥ 99% | ≥ 98% | 0% (10:12-14:50) | Incumple SLA |

### 2.3 Por qué nadie lo vio

Durante las 3 horas y 8 minutos que el incidente pasó inadvertido, **todo el monitoreo existente indicaba normalidad**:

| Señal vigilada | Valor durante el incidente | Veredicto |
|---|---|---|
| CPU de EC2 | máximo 46% | Normal |
| CPU de RDS | máximo 71% | Normal |
| Health checks HTTP | 200 OK | Normal |
| Backends de HAProxy | todos UP | Normal |
| Respuesta de la agenda | `201 Created` | Normal |

El problema es que **ninguna de esas señales mide si el negocio funciona**. La agenda respondía `201 Created` sin escribir en la base de datos: para la infraestructura, cada petición era un éxito; para la empresa, cada petición era un cliente perdido.

Las señales que sí lo habrían delatado **ya existían** en los endpoints `/metrics` y en los archivos de log de cada plataforma. Nadie las recolectaba.

**Causa raíz:** ausencia de observabilidad orientada al negocio. No faltaba infraestructura ni faltaban datos; faltaba mirar los datos correctos.

## 3. Objetivos de la observabilidad

| # | Objetivo | Métrica de cumplimiento | Resultado obtenido |
|---|---|---|---|
| 1 | Detectar una falla silenciosa de negocio sin intervención humana | MTTD < 2 min (antes: 3 h 08 min) | **42 segundos** |
| 2 | Separar la salud técnica de la salud del negocio | Dos dashboards independientes con sus propios SLI | Cumplido |
| 3 | Centralizar los logs de las 6 plataformas | Un Log Group con 6 streams y retención definida | Cumplido |
| 4 | Convertir una línea de log en una alarma accionable | Filtro métrico → alarma → correo | Cumplido |
| 5 | Expresar el impacto en pesos, no en porcentajes | Pérdida en CLP por minuto, en tiempo real y por causa | Cumplido |
| 6 | Operar bajo un costo defendible ante la gerencia | Costo anual < pérdida de 1 minuto de incidente | **USD 497/año contra CLP 557.000/min** |

El objetivo 5 es el que distingue esta solución. Un panel que informa "disponibilidad 98,6%" no mueve a nadie a actuar un sábado por la mañana. Un panel que informa "se están perdiendo $557.000 por minuto" sí.

## 4. Desarrollo de la solución

### 4.1 Arquitectura

```
EC2 t3.medium (LabInstanceProfile) · us-east-1
 HAProxy :80 :8404 ─ web :8081  stock :8082  agenda :8083  crm :8084  pagos :8085  gateway :8086  postgres
        │ /metrics                                  │ /var/log/andysmotors/*.log
        ▼                                           ▼
 Prometheus :9090 ◄─ node_exporter :9100     CloudWatch Agent ──► CloudWatch Logs /andysmotors/plataformas
        │                                                          ├─ filtros métricos (namespace AndysMotors)
        ▼                                                          ├─ alarmas ──► SNS andysmotors-alertas ──► correo
 Grafana :3000 (Infraestructura · Negocio · Costos y Pérdidas) ◄───┴─ dashboard AndysMotors-EFT-Incidente
```

**Por qué dos sistemas de monitoreo y no uno.** Resuelven problemas distintos, y el incidente necesitaba los dos:

| | Prometheus + Grafana | AWS CloudWatch |
|---|---|---|
| Qué aporta | Métricas de negocio en tiempo real, consultables con PromQL y graficables con semáforo por SLO | Logs centralizados, métricas derivadas de los logs y alarmas administradas |
| Por qué es necesario | Permite construir indicadores que no existen de fábrica, como "visitas pedidas contra visitas registradas" o la pérdida en CLP por minuto | Sigue funcionando aunque la instancia se degrade: la alarma y el correo no dependen del servidor vigilado |
| Qué no resuelve | Vive en la misma instancia: si el servidor cae, el monitoreo cae con él | No permite construir en vivo indicadores compuestos de negocio con la flexibilidad de PromQL |

Un monitoreo que se apaga junto con el servidor vigilado no sirve para un incidente de Nivel 1. Por eso la alarma y la notificación viven en AWS, fuera de la instancia, mientras el análisis fino y los dashboards ejecutivos viven en Grafana.

**Decisiones técnicas concretas:**

- **`network_mode: host`** en el stack de monitoreo: Prometheus necesita alcanzar los `/metrics` de las 6 plataformas y de HAProxy, que corren en la red del host. Evita una capa de NAT y mantiene los targets direccionables como `localhost:PUERTO`.
- **Dashboards como código** (JSON provisionado) en lugar de creados a mano: el entorno se reconstruye completo con `terraform apply`, sin rehacer paneles. Es reproducible y versionable.
- **`LabInstanceProfile`** en vez de llaves de acceso: el agente de CloudWatch y Grafana publican y leen sin credenciales en disco.
- **Retención de 7 días** en los logs y **15 días / 2 GB** en Prometheus: suficiente para investigar un incidente y acotado para no inflar la factura.

### 4.2 Métricas de infraestructura (Prometheus)

| Archivo | Contenido |
|---|---|
| [`monitoreo/docker-compose.yml`](monitoreo/docker-compose.yml) | Prometheus, node_exporter y Grafana (retención de 15 días / 2 GB) |
| [`monitoreo/prometheus/prometheus.yml`](monitoreo/prometheus/prometheus.yml) | 8 targets: 6 plataformas, HAProxy y node_exporter |
| [`monitoreo/prometheus/reglas.yml`](monitoreo/prometheus/reglas.yml) | SLIs precalculados (recording rules) |
| [`monitoreo/prometheus/consultas_promql.md`](monitoreo/prometheus/consultas_promql.md) | Consultas PromQL |
| [`monitoreo/grafana/provisioning/`](monitoreo/grafana/provisioning/) | Datasources y los 3 dashboards como código |

**Evidencia — los 9 targets activos:**

![Targets de las 6 plataformas en estado UP](evidencias/promql/01-prometheus-targets-plataformas.png)

*Las 6 plataformas (`andysmotors-plataformas` 6/6 UP), cada una exponiendo su `/metrics`.*

![Targets de HAProxy, node_exporter y Prometheus en estado UP](evidencias/promql/02-prometheus-targets-infra.png)

*Los 3 targets restantes: `haproxy-borde` 1/1, `node-ec2` 1/1 y `prometheus` 1/1. Total: 9 targets UP.*

> **Por completar:** captura de cada consulta de [`consultas_promql.md`](monitoreo/prometheus/consultas_promql.md) ejecutada en Grafana Explore mientras su falla estaba activa, en `evidencias/promql/`.

### 4.3 Instrumentación y logs (CloudWatch)

| Archivo | Contenido |
|---|---|
| [`cloudwatch/amazon-cloudwatch-agent.json`](cloudwatch/amazon-cloudwatch-agent.json) | 6 logs → `/andysmotors/plataformas` (retención 7 días), memoria y disco |
| [`cloudwatch/dashboard-incidente.json`](cloudwatch/dashboard-incidente.json) | Dashboard unificado `AndysMotors-EFT-Incidente` |
| [`cloudwatch/configurar_cloudwatch.sh`](cloudwatch/configurar_cloudwatch.sh) | Filtros, SNS, alarmas, dashboard y etiquetas |

| Métrica personalizada | Patrón del filtro |
|---|---|
| `AgendamientosDescartados` | `{ $.mensaje = "agendamiento descartado sin persistir" }` |
| `OportunidadesHuerfanas` | `{ $.mensaje = "oportunidad creada sin cliente asociado" }` |
| `PagosLentos` | `{ $.servicio = "pagos" && $.duracion_ms > 3000 }` |

> **Por completar:** capturas en `evidencias/cloudwatch/` del Log Group `/andysmotors/plataformas` con sus 6 streams y la retención de 7 días, de los 3 filtros métricos, y del dashboard `AndysMotors-EFT-Incidente` con los datos del incidente.

### 4.4 Alarmas y notificaciones

| Alarma | Condición | Justificación |
|---|---|---|
| `AndysMotors-Agenda-Silenciosa` | Suma ≥ 1 en 1 min, 1 de 1 | Línea base 0; cada evento es un cliente que llega sin cita |
| `AndysMotors-Pagos-Lentos` | Suma ≥ 5 en 1 min, 2 de 3 | Pagos sobre el SLA de 3 s; 2 de 3 filtra picos aislados del proveedor |

**Trazabilidad verificada en la simulación del 11-12-2026.**

La simulación se lanzó a las **03:07:50 UTC** (00:07:50 hora de Chile) con `--velocidad 12`. La cadena completa, desde que la aplicación escribe una línea de log hasta que llega el correo:

| # | Eslabón | Qué ocurre | Hora (UTC) |
|---|---|---|---|
| 1 | **Aplicación** | `agenda` empieza a responder `201 Created` sin persistir y escribe `agendamiento descartado sin persistir` en su log | 03:13:50 |
| 2 | **CloudWatch Agent** | Envía la línea al Log Group `/andysmotors/plataformas`, stream de `agenda` | ~03:13:55 |
| 3 | **Filtro métrico** | `AgendamientosDescartados` detecta el patrón `{ $.mensaje = "agendamiento descartado sin persistir" }` y publica en el namespace `AndysMotors` | 03:13:00 (datapoint) |
| 4 | **Métrica** | El datapoint registra **5,0**, sobre una línea base histórica de 0 | 03:13:00 |
| 5 | **Alarma** | `AndysMotors-Agenda-Silenciosa` pasa de `OK` a `ALARM`: *1 de 1 datapoint ≥ umbral de 1,0* | 03:14:32 |
| 6 | **SNS → correo** | `andysmotors-alertas` entrega la notificación al responsable | 03:14:32 |

**Tiempo total desde la falla hasta el correo: 42 segundos.**

| | Incidente real | Con esta solución |
|---|---|---|
| Cómo se detectó | Llamada telefónica de la sucursal Maipú | Correo automático |
| Tiempo hasta detectar | **3 h 08 min** | **42 segundos** |
| Alertas automáticas | 0 | 1, con su runbook en la descripción |

La descripción de la alarma viaja dentro del correo y señala el siguiente paso: *"AC-5: agendamiento confirmado al cliente pero no guardado (agenda_silenciosa). Cada evento es un cliente que llegará sin cita. Runbook: dashboard AndysMotors-EFT-Incidente."* Quien recibe la alerta sabe qué pasó, por qué importa y dónde mirar.

**Evidencia disponible:**

![Suscripción de SNS confirmada](evidencias/cloudwatch/01-sns-suscripcion-confirmada.png)

*Eslabón 6: la suscripción al tópico `andysmotors-alertas` confirmada, con su ARN.*

![Correo de la alarma entregado por SNS](evidencias/cloudwatch/02-correo-alarma-estado-ok.png)

*El correo que entrega SNS, aquí con la alarma `AndysMotors-Pagos-Lentos` volviendo a `OK`. Trae el nombre de la alarma, el cambio de estado, la descripción con el runbook y el dato exacto que cruzó el umbral.*

> **Por completar:** capturas de los eslabones 1 a 5 (línea de log en el stream, filtro métrico, gráfico de la métrica y alarma en estado `ALARM` en la consola) y del correo de `ALARM` recibido a las 03:14:32 UTC.

### 4.5 Umbrales y semaforización

| Indicador | Verde | Amarillo (bajo SLO) | Rojo (bajo SLA) |
|---|---|---|---|
| Disponibilidad (%) | ≥ 99,5 | 99,0 a 99,5 | < 99,0 |
| Latencia p95 (s) | ≤ 2 | 2 a 3 | > 3 |
| Éxito de agenda (%) | ≥ 99 | 98 a 99 | < 98 |
| Rechazo de pagos (%) | ≤ 4 | 4 a 10 | > 10 |

### 4.6 Estrategia FinOps

Taxonomía aplicada a EC2, discos, grupo de seguridad, Log Group, tópico SNS, alarmas y dashboard:

| Tag | Valor |
|---|---|
| `Proyecto` | AndysMotors-Observabilidad |
| `Entorno` | Laboratorio |
| `CentroDeCostos` | TI-Observabilidad |
| `Responsable` | Equipo-SRE |
| `Incidente` | INC-2026-1114 |

> **Por completar:** captura del Tag Editor (Resource Groups → Tag Editor, filtrando por `Proyecto = AndysMotors-Observabilidad`) con los recursos etiquetados, en `evidencias/finops/`.

**Costo mensual de la observabilidad (precios de lista us-east-1):**

| Recurso | Cálculo | USD/mes |
|---|---|---|
| EC2 t3.medium | 730 h × 0,0416 | 30,37 |
| EBS gp3 20 GB | 20 × 0,08 | 1,60 |
| Ingesta de logs | ~8,3 GB × 0,50 | 4,16 |
| Almacenamiento de logs (7 días) | ~2 GB × 0,03 | 0,06 |
| Métricas personalizadas | 5 × 0,30 | 1,50 |
| Alarmas | 2 × 0,10 | 0,20 |
| Dashboard CloudWatch | 1 × 3,00 | 3,00 |
| Consultas Logs Insights | estimado | 0,50 |
| **Total** | | **41,39** (≈ CLP 39.320) |

**Costo-beneficio:**

| Indicador | Valor |
|---|---|
| Costo anual de la observabilidad | USD 496,68 ≈ **CLP 471.846** |
| Pérdida promedio por minuto del incidente | 154.843.440 / 278 min = **CLP 556.991/min** |
| Impacto con la solución (2 min detección + 15 min reconocer + 75 min mitigar) | 92 min × 556.991 = CLP 51.243.172 |
| **Pérdida evitada por incidente** | **CLP 103.600.268** (≈ USD 109.053) |
| Retorno | 219 veces el costo anual |
| Punto de equilibrio | Un año de observabilidad cuesta menos que **1 minuto** de incidente |

### 4.7 Evidencias dinámicas

Los tres dashboards se grabaron reaccionando en tiempo real durante la simulación del 11-12-2026. Cada clip lleva incrustada **la hora real** y un rótulo con la falla que está actuando.

| Dashboard | Audiencia | Evidencia | Duración | Qué se ve |
|---|---|---|---|---|
| Negocio | Gerencia comercial | [`evidencias/dashboards/clip-1-negocio.mp4`](evidencias/dashboards/clip-1-negocio.mp4) | 3:55 | Línea base con ambas curvas juntas → caída a 6,9% de visitas registradas → recuperación tras el rollback |
| Infraestructura | Equipo técnico | [`evidencias/dashboards/clip-2-infraestructura.mp4`](evidencias/dashboards/clip-2-infraestructura.mp4) | 1:50 | p95 de 5 ms a 1,72 s y disponibilidad por debajo del SLO de 99% |
| Costos y Pérdidas | Gerencia general | [`evidencias/dashboards/clip-3-costos-perdidas.mp4`](evidencias/dashboards/clip-3-costos-perdidas.mp4) | 2:00 | Pérdida por minuto en su máximo y quiebre a la baja al apagarse cada falla |

**Capturas estáticas del incidente:**

![Los tres dashboards provisionados en Grafana](evidencias/dashboards/00-los-tres-dashboards.png)

*Los tres dashboards cargados como código desde `monitoreo/grafana/provisioning/`, cada uno con sus etiquetas.*

![Visitas registradas en 0,0% mientras la infraestructura sigue verde](evidencias/dashboards/01-negocio-cero-por-ciento.png)

*El panel de éxito de agenda en **0,0%**: ninguna visita se está guardando. Al mismo tiempo, la infraestructura no reporta un solo error.*

![Divergencia entre visitas pedidas y visitas registradas](evidencias/dashboards/02-negocio-tijera.png)

*La tijera. La curva azul son las visitas que los clientes piden; la verde, las que quedan guardadas. A partir de `agenda_silenciosa` dejan de coincidir y no se vuelven a juntar.*

![Latencia p95 disparada en cuatro plataformas](evidencias/dashboards/03-infra-db-lenta.png)

*`db_lenta` activa: el p95 salta de 5 ms a más de un segundo en `stock`, `crm`, `pagos` y `web`, y la disponibilidad cae bajo el SLO de 99%. **`agenda` sigue en 4,78 ms**, porque ya no consulta la base de datos.*

![Pérdida acumulada creciendo, desglosada por causa](evidencias/dashboards/04-costos-durante.png)

*El dashboard de Costos traduce la falla a pesos y separa la pérdida por causa: visitas, CRM y pagos.*

![Las fallas conviviendo en el dashboard de Negocio](evidencias/dashboards/05-negocio-pico.png)

*El peor momento: 0% de agendas, 0% de oportunidades vinculadas, los pagos rechazándose en masa y más de 900 visitas perdidas repartidas en las cinco sucursales.*

![Máximo de pérdida por minuto](evidencias/dashboards/06-costos-pico-maximo.png)

*Pico de pérdida con las tres causas apiladas. El panel de la derecha muestra, en el mismo plano, lo que cuesta la observabilidad al mes.*

**Un detalle que conviene señalar en la defensa:** mientras `db_lenta` degradaba a `stock`, `crm`, `pagos` y `web`, la plataforma `agenda` se mantuvo en **4,78 ms**, la más rápida de todas. No porque funcionara bien, sino porque había dejado de escribir en la base de datos. En un monitoreo puramente técnico, la plataforma averiada era la que mejor se veía.

> **Nota sobre las magnitudes:** la simulación corre el reloj a x12 sobre un tráfico sintético, de modo que las cifras absolutas de pérdida que muestran los clips están amplificadas. Las cifras que se defienden son las del post-mortem: CLP 154.843.440 en total y CLP 556.991 por minuto. Los dashboards demuestran el **mecanismo** de detección y el desglose por causa, no la magnitud del sábado 14-11.

### 4.8 Tiempos de detección

Horas tomadas de la bitácora de la corrida del 11-12-2026 (`--velocidad 12`, inicio 03:07:50 UTC).

| Falla | ON (UTC) | Cómo se detecta | Tiempo | En el post-mortem |
|---|---|---|---|---|
| `agenda_silenciosa` | 03:13:50 | **Alarma automática** + correo SNS | **42 s** | 3 h 08 min, por teléfono |
| `db_lenta` | 03:18:14 | Panel de latencia p95, Infraestructura | < 1 min (visual) | No detectada |
| `gateway_lento` | 03:21:10 | **Alarma** `AndysMotors-Pagos-Lentos` + panel | Por confirmar con el correo | No detectada |
| `crm_huerfano` | 03:23:38 | Panel de oportunidades con cliente, Negocio | < 1 min (visual) | No detectada |
| `gateway_rechazos` | 03:25:20 | Panel de resultado de pagos, Negocio | < 1 min (visual) | Ticket P3 a las 12:45, sin escalar |

Dos matices honestos sobre esta tabla:

1. Solo las dos primeras filas corresponden a **detección automática**. Las otras tres se vuelven visibles en los dashboards de inmediato, pero requieren que alguien esté mirando. Son el argumento para una segunda iteración: convertir esos tres paneles en alarmas.
2. El tiempo "visual" se mide contra el refresco de 10 segundos de los dashboards; no es un MTTD comparable al de una alarma.

Aun así, el contraste con el incidente real es el que importa: de **cinco fallas encadenadas**, el monitoreo anterior detectó cero, y la empresa se enteró por un reclamo tres horas después.

**Cómo se ejecutó la simulación:**

![Verificación de las cinco plataformas antes de simular](evidencias/simulacion/01-verificacion-5-plataformas.png)

*Antes de lanzar: las cinco plataformas que reciben los escenarios de falla responden `200` al panel `/admin/fallas`.*

![Plan de la línea de tiempo del incidente](evidencias/simulacion/02-plan-linea-de-tiempo.png)

*El plan que imprime `simular_incidente.py`: en qué minuto real entra y sale cada falla.*

![Arranque de la simulación y bitácora generada](evidencias/simulacion/03-bitacora-en-pantalla.png)

*Arranque real a las 03:07:50 UTC con `--velocidad 12`: entorno verificado, partida desde un entorno limpio y ruta de la bitácora CSV.*

> **Por completar:** adjuntar `evidencias/simulacion/bitacora_incidente_20261211-030750.csv` descargado de la instancia, y confirmar la hora del correo de `AndysMotors-Pagos-Lentos` en estado `ALARM`.

### 4.9 Presentación de la defensa

[`presentacion/Presentacion_EFT_AndysMotors_Alonso_Mieres.pptx`](presentacion/Presentacion_EFT_AndysMotors_Alonso_Mieres.pptx) — 14 diapositivas para una defensa de 10 a 15 minutos ante audiencia mixta, apoyada solo en las evidencias de este repositorio, **sin consola en vivo**. Cada diapositiva incluye notas del orador.

| Bloque | Diapositivas | Contenido |
|---|---|---|
| El problema | 2 a 4 | El costo del incidente, las cinco fallas y por qué el monitoreo no las vio |
| La solución | 5 | La arquitectura y la justificación de los dos sistemas de monitoreo |
| Los dashboards | 6 a 9 | Las capturas de `evidencias/dashboards/` comentadas una por una |
| Trazabilidad | 10 y 11 | La cadena del log al correo y el contenido de la notificación |
| FinOps y cierre | 12 a 14 | Costo contra pérdida evitada, comparación antes/después y conclusión |

## 5. Conclusiones

El incidente INC-2026-1114 no ocurrió porque faltara infraestructura. La CPU nunca pasó del 46%, los health checks respondieron 200 durante toda la mañana y HAProxy mostró sus backends en verde de principio a fin. Ocurrió porque **el monitoreo medía si el servidor estaba vivo, no si el negocio estaba funcionando**.

La solución implementada cambia esa pregunta. Los tres dashboards no miden lo mismo con distinta pintura: miden cosas distintas para públicos distintos.

| Dashboard | La pregunta que responde | A quién le sirve |
|---|---|---|
| Infraestructura | ¿Está sano el sistema? | Equipo técnico |
| Negocio | ¿Están ocurriendo las transacciones que deberían ocurrir? | Gerencia comercial |
| Costos y Pérdidas | ¿Cuánto dinero se está perdiendo ahora mismo? | Gerencia general |

**Lo que se demostró en la simulación:**

| Indicador | Antes | Con la solución |
|---|---|---|
| Detección de la agenda silenciosa | 3 h 08 min | **42 segundos** |
| Alertas automáticas | 0 | 2 alarmas con notificación por correo |
| Visibilidad del negocio | Ninguna | 3 dashboards con semáforo por SLO |
| Impacto estimado del mismo incidente | CLP 154.843.440 | ≈ CLP 51.243.172 |
| **Pérdida evitada** | | **≈ CLP 103.600.268** |

**El argumento económico.** La observabilidad cuesta **USD 41,39 al mes**, unos **CLP 471.846 al año**. El incidente destruyó **CLP 556.991 por minuto**. Un año completo de observabilidad cuesta menos que **un solo minuto** de ceguera.

**Lo que esta solución todavía no cubre.** Tres de las cinco fallas se ven en los dashboards pero no disparan alarma: dependen de que alguien esté mirando. La siguiente iteración natural es convertir los paneles de CRM huérfano y de rechazo de pagos en alarmas con su propio umbral, y agregar un SLI compuesto de "salud del embudo comercial" que vigile las tres etapas —agenda, CRM y pago— como una sola cadena.

**La lección.** Un sistema puede estar técnicamente impecable y comercialmente muerto al mismo tiempo. Durante tres horas, el servidor más rápido de Andys Motors fue justamente el que había dejado de hacer su trabajo. Medir disponibilidad no es medir valor, y la diferencia entre ambas cosas costó 154 millones de pesos.
