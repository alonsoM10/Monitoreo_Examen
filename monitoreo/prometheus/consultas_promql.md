# Consultas PromQL

## Aislamiento de fallas de infraestructura

| # | Pregunta | Consulta | Falla que aísla |
|---|---|---|---|
| 1 | ¿Qué plataforma devuelve errores 5xx? (SLI de disponibilidad, %) | `100 * (1 - sum by (servicio) (rate(http_requests_total{status_code=~"5.."}[5m])) / sum by (servicio) (rate(http_requests_total[5m])))` | Pagos bajo 99,5% con el proveedor caído |
| 2 | ¿Qué plataforma está lenta? (p95, s) | `histogram_quantile(0.95, sum by (le, servicio) (rate(http_request_duration_seconds_bucket[5m])))` | `db_lenta` (suben stock, agenda, crm y pagos a la vez) |
| 3 | ¿La lentitud es propia o de una dependencia? (p95, s) | `histogram_quantile(0.95, sum by (le, servicio, destino) (rate(dependencia_request_duration_seconds_bucket[5m])))` | `gateway_lento`: solo sube `destino="gateway-externo"` |
| 4 | ¿El proveedor está rechazando pagos? (%) | `100 * sum(rate(http_requests_total{servicio="pagos",status_code="402"}[5m])) / sum(rate(http_requests_total{servicio="pagos"}[5m]))` | `gateway_rechazos` (normal 4%, falla ~45%) |
| 5 | ¿El servidor es la causa? (CPU, %) | `100 * (1 - avg by (instance) (rate(node_cpu_seconds_total{mode="idle"}[5m])))` | Descarta la EC2: la CPU no cambia en ninguna falla |
| 6 | ¿Algún target dejó de responder? | `count by (job) (up == 0)` | Plataforma caída o scrape roto |
| 7 | ¿Se llenará el disco en 24 h? | `predict_linear(node_filesystem_avail_bytes{mountpoint="/"}[1h], 24*3600) < 0` | Crecimiento de logs y datos de Prometheus |

## Negocio (dashboard de Negocio)

| Panel | Consulta | Umbral |
|---|---|---|
| Éxito de agenda (%) | `agenda:exito_negocio:pct5m` | verde ≥ 99, amarillo ≥ 98, rojo < 98 |
| Agendamientos solicitados vs. confirmados (/min) | `sum(rate(agendamientos_solicitados_total[5m]))*60` y `sum(rate(agendamientos_confirmados_total[5m]))*60` | La brecha es la falla |
| Oportunidades vinculadas (%) | `crm:vinculacion:pct5m` | verde ≥ 99, rojo < 98 |
| Pagos por resultado (/min) | `sum by (resultado) (rate(pagos_total[5m]))*60` | — |
| Rechazo de pagos (%) | `pagos:rechazo:pct5m` | verde ≤ 4, amarillo ≤ 10, rojo > 10 |
| Monto aprobado (CLP/h) | `sum(rate(monto_transado_clp_total[5m]))*3600` | — |

## Pérdidas en CLP (dashboard de Costos y Pérdidas)

Parámetros de la sección 4.2 del post-mortem. Es el valor en riesgo bruto, antes del recontacto.
`$__range` = rango elegido en Grafana.

| Panel | Consulta |
|---|---|
| Pérdida por agenda (CLP) | `(sum(increase(agendamientos_solicitados_total[$__range])) - sum(increase(agendamientos_confirmados_total[$__range]))) * 279720` |
| Pérdida por CRM (CLP) | `(sum(increase(oportunidades_creadas_total[$__range])) - sum(increase(oportunidades_vinculadas_total[$__range]))) * 186480` |
| Pérdida por pagos (CLP) | `clamp_min(sum(increase(pagos_total{resultado!="aprobado"}[$__range])) - 0.04 * sum(increase(pagos_total[$__range])), 0) * 0.22 * 1132200` |
| Pérdida por minuto ahora (CLP/min) | Las mismas tres con `rate(...[5m]) * 60` en lugar de `increase(...[$__range])`, sumadas |
