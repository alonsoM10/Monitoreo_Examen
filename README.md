# Andys Motors: plan de observabilidad frente al incidente INC-2026-1114

**ADY1103 Monitoreo y Observabilidad · Evaluación Final Transversal**
Alonso Mieres Fuentes · Profesor: Andrés Sánchez Ossandón

## Declaración de uso de Inteligencia Artificial

<!-- TODO (obligatorio): herramienta, para qué la usaste y los prompts. -->

---

## 1. Introducción

<!-- TODO: negocio de Andys Motors (5 sucursales, el sitio no vende: catálogo, contacto y agenda;
la venta se cierra en el CRM y se paga en Pagos con un proveedor externo) y qué se hizo en EP1 a EP4. -->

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

<!-- TODO: por qué no se vio (CPU máx. 46%, health checks 200, HAProxy verde) y causa raíz. -->

## 3. Objetivos de la observabilidad

<!-- TODO: objetivos medibles. Ej.: detectar agenda_silenciosa en < 2 min (vs 3 h 08 min);
separar salud técnica de salud del negocio; centralizar logs; alarma de negocio a soporte;
mostrar la pérdida en CLP en tiempo real. -->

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

<!-- TODO: justifica la arquitectura (Prometheus = métricas de negocio en tiempo real con PromQL;
CloudWatch = logs centralizados y alarma administrada que no depende del servidor; network_mode: host). -->

### 4.2 Métricas de infraestructura (Prometheus)

| Archivo | Contenido |
|---|---|
| [`monitoreo/docker-compose.yml`](monitoreo/docker-compose.yml) | Prometheus, node_exporter y Grafana (retención de 15 días / 2 GB) |
| [`monitoreo/prometheus/prometheus.yml`](monitoreo/prometheus/prometheus.yml) | 8 targets: 6 plataformas, HAProxy y node_exporter |
| [`monitoreo/prometheus/reglas.yml`](monitoreo/prometheus/reglas.yml) | SLIs precalculados (recording rules) |
| [`monitoreo/prometheus/consultas_promql.md`](monitoreo/prometheus/consultas_promql.md) | Consultas PromQL |
| [`monitoreo/grafana/provisioning/`](monitoreo/grafana/provisioning/) | Datasources y los 3 dashboards como código |

<!-- TODO: captura de Status > Targets con todo UP. -->
<!-- TODO: captura de cada consulta PromQL durante su falla. -->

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

<!-- TODO: captura del Log Group con 6 streams y del dashboard unificado. -->

### 4.4 Alarmas y notificaciones

| Alarma | Condición | Justificación |
|---|---|---|
| `AndysMotors-Agenda-Silenciosa` | Suma ≥ 1 en 1 min, 1 de 1 | Línea base 0; cada evento es un cliente que llega sin cita |
| `AndysMotors-Pagos-Lentos` | Suma ≥ 5 en 1 min, 2 de 3 | Pagos sobre el SLA de 3 s; 2 de 3 filtra picos aislados del proveedor |

<!-- TODO: secuencia de trazabilidad con horas de la bitácora:
línea de log → Log Group → filtro → métrica → ALARM → correo SNS. -->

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

<!-- TODO: captura de Tag Editor con los recursos etiquetados. -->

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

<!-- TODO: GIFs en evidencias/ (antes, durante y después de cada falla) -->

| Dashboard | Audiencia | Evidencia |
|---|---|---|
| Infraestructura | Equipo técnico | `evidencias/dashboards/infraestructura.gif` |
| Negocio | Gerencia comercial | `evidencias/dashboards/negocio.gif` |
| Costos y Pérdidas | Gerencia general | `evidencias/dashboards/costos_perdidas.gif` |

### 4.8 Tiempos de detección

<!-- TODO: completar con evidencias/bitacora_incidente_*.csv -->

| Falla | ON (bitácora) | Detectada (alarma o panel) | Tiempo | Post-mortem |
|---|---|---|---|---|
| `agenda_silenciosa` | | | | 3 h 08 min |
| `db_lenta` | | | | no detectada |
| `gateway_lento` | | | | no detectada |
| `crm_huerfano` | | | | no detectada |
| `gateway_rechazos` | | | | ticket P3 a las 12:45 |

## 5. Conclusiones

<!-- TODO: impacto de la observabilidad y cómo detecta el problema a tiempo. -->
