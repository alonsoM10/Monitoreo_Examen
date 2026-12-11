variable "aws_region" {
  description = "Region de AWS (Learner Lab: us-east-1)."
  type        = string
  default     = "us-east-1"
}

variable "admin_cidr" {
  description = "Origen permitido para Grafana, Prometheus y HAProxy stats. Por defecto abierto (laboratorio); en produccion usar tu IP /32."
  type        = string
  default     = "0.0.0.0/0"
  validation {
    condition     = can(cidrhost(var.admin_cidr, 0))
    error_message = "Debe ser un CIDR valido, por ejemplo 200.83.12.45/32."
  }
}

variable "instance_type" {
  description = "11 contenedores (8 del caso + 3 de monitoreo): t3.medium (4 GB). Con t3.small se queda sin memoria."
  type        = string
  default     = "t3.medium"
}

variable "key_name" {
  description = "Par de llaves que trae el Learner Lab."
  type        = string
  default     = "vockey"
}

variable "repo_caso" {
  description = "Repositorio del profesor con el entorno de Andys Motors."
  type        = string
  default     = "https://github.com/asanchezo-duoc/ADY1103-Activities.git"
}

variable "repo_monitoreo" {
  description = "Este repositorio: stack de monitoreo y configuracion de CloudWatch."
  type        = string
  default     = "https://github.com/alonsoM10/Monitoreo_Examen.git"
}
