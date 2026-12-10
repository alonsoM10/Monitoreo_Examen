#!/usr/bin/env bash
# Crea en CloudWatch todo lo de AC-4, AC-5 y AC-6 del post-mortem:
# filtros metricos, topico SNS, alarmas, dashboard unificado y etiquetas FinOps.
#
# Se ejecuta DENTRO de la EC2 (usa el rol LabRole de la instancia, sin llaves):
#   export ALERTA_EMAIL=tu_correo@ejemplo.com
#   bash configurar_cloudwatch.sh
# Requisito: el CloudWatch Agent ya envio logs (el Log Group debe existir).
# Despues de correrlo, confirma la suscripcion desde el correo que envia AWS.

set -euo pipefail                                  # corta ante cualquier error

REGION=us-east-1
LOG_GROUP=/andysmotors/plataformas                 # mismo grupo que en la EP3
NS=AndysMotors                                     # namespace de las metricas de negocio
EMAIL=${ALERTA_EMAIL:?Define ALERTA_EMAIL con el correo de soporte}
CUENTA=$(aws sts get-caller-identity --query Account --output text)

# Taxonomia FinOps (ajustar a la definida en la EP4). Misma lista para todos los recursos.
TAGS_KV="Proyecto=AndysMotors-Observabilidad Entorno=Laboratorio CentroDeCostos=TI-Observabilidad Responsable=Equipo-SRE Incidente=INC-2026-1114"
TAGS_SNS=$(for t in $TAGS_KV; do echo -n "Key=${t%%=*},Value=${t#*=} "; done)    # formato Key=,Value=
TAGS_LOGS=$(echo "$TAGS_KV" | tr ' ' ',')                                          # formato k=v,k=v

# --- 1. Filtros metricos: convierten un evento de log en una metrica (valor 1, 0 si no hay eventos)
#     defaultValue=0 evita INSUFFICIENT_DATA cuando no hay fallas.
crear_filtro () {   # $1 nombre de la metrica, $2 patron
  aws logs put-metric-filter --region "$REGION" --log-group-name "$LOG_GROUP" \
    --filter-name "$1" --filter-pattern "$2" \
    --metric-transformations "metricName=$1,metricNamespace=$NS,metricValue=1,defaultValue=0"
}
crear_filtro AgendamientosDescartados '{ $.mensaje = "agendamiento descartado sin persistir" }'   # agenda_silenciosa
crear_filtro OportunidadesHuerfanas   '{ $.mensaje = "oportunidad creada sin cliente asociado" }' # crm_huerfano
crear_filtro PagosLentos              '{ $.servicio = "pagos" && $.duracion_ms > 3000 }'         # gateway_lento (SLA p95 3 s)

# --- 2. Topico SNS: la alarma publica aqui y el topico reparte a los suscriptores (Pub/Sub)
TOPIC_ARN=$(aws sns create-topic --region "$REGION" --name andysmotors-alertas \
  --tags $TAGS_SNS --query TopicArn --output text)
aws sns subscribe --region "$REGION" --topic-arn "$TOPIC_ARN" \
  --protocol email --notification-endpoint "$EMAIL"

# --- 3. Alarmas sobre metricas personalizadas de negocio
# Agenda: >= 1 descartado en 1 minuto. Linea base = 0 y cada evento es un cliente sin cita.
aws cloudwatch put-metric-alarm --region "$REGION" \
  --alarm-name AndysMotors-Agenda-Silenciosa \
  --alarm-description "AC-5: agendamiento confirmado al cliente pero no guardado (agenda_silenciosa). Cada evento es un cliente que llegara sin cita. Runbook: dashboard AndysMotors-EFT-Incidente." \
  --namespace "$NS" --metric-name AgendamientosDescartados \
  --statistic Sum --period 60 --evaluation-periods 1 --datapoints-to-alarm 1 \
  --threshold 1 --comparison-operator GreaterThanOrEqualToThreshold \
  --treat-missing-data notBreaching \
  --alarm-actions "$TOPIC_ARN" --ok-actions "$TOPIC_ARN" \
  --tags $TAGS_SNS

# Pagos: >= 5 pagos sobre el SLA de 3 s en 2 de 3 minutos (filtra picos aislados del proveedor).
aws cloudwatch put-metric-alarm --region "$REGION" \
  --alarm-name AndysMotors-Pagos-Lentos \
  --alarm-description "Pagos sobre el SLA de latencia (3 s): proveedor externo degradado (gateway_lento)." \
  --namespace "$NS" --metric-name PagosLentos \
  --statistic Sum --period 60 --evaluation-periods 3 --datapoints-to-alarm 2 \
  --threshold 5 --comparison-operator GreaterThanOrEqualToThreshold \
  --treat-missing-data notBreaching \
  --alarm-actions "$TOPIC_ARN" --ok-actions "$TOPIC_ARN" \
  --tags $TAGS_SNS

# --- 4. Dashboard unificado (el JSON esta versionado en este repo)
sed "s/__CUENTA__/$CUENTA/g" "$(dirname "$0")/dashboard-incidente.json" > /tmp/dashboard.json
aws cloudwatch put-dashboard --region "$REGION" \
  --dashboard-name AndysMotors-EFT-Incidente --dashboard-body file:///tmp/dashboard.json
aws cloudwatch tag-resource --region "$REGION" \
  --resource-arn "arn:aws:cloudwatch::$CUENTA:dashboard/AndysMotors-EFT-Incidente" --tags $TAGS_SNS

# --- 5. Etiquetas FinOps en el resto: Log Group, EC2, sus discos y su grupo de seguridad
aws logs tag-resource --region "$REGION" \
  --resource-arn "arn:aws:logs:$REGION:$CUENTA:log-group:$LOG_GROUP" --tags "$TAGS_LOGS"

TOKEN=$(curl -s -X PUT http://169.254.169.254/latest/api/token -H "X-aws-ec2-metadata-token-ttl-seconds: 60")  # IMDSv2
IID=$(curl -s -H "X-aws-ec2-metadata-token: $TOKEN" http://169.254.169.254/latest/meta-data/instance-id)
VOLS=$(aws ec2 describe-instances --region "$REGION" --instance-ids "$IID" \
  --query 'Reservations[0].Instances[0].BlockDeviceMappings[].Ebs.VolumeId' --output text)
SGS=$(aws ec2 describe-instances --region "$REGION" --instance-ids "$IID" \
  --query 'Reservations[0].Instances[0].SecurityGroups[].GroupId' --output text)
aws ec2 create-tags --region "$REGION" --resources "$IID" $VOLS $SGS --tags $TAGS_SNS

echo "Listo. Confirma la suscripcion SNS en $EMAIL antes de simular el incidente."
