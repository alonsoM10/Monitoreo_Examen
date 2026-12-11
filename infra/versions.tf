terraform {
  required_version = ">= 1.5"
  required_providers {
    aws = {
      source  = "hashicorp/aws"
      version = "~> 5.0"
    }
  }
}

provider "aws" {
  region = var.aws_region # el Learner Lab habilita us-east-1

  # Taxonomia FinOps: toda etiqueta definida aqui se aplica sola a cada recurso
  # que crea Terraform, asi ninguno queda sin atribucion de costo.
  default_tags {
    tags = local.tags_finops
  }
}

locals {
  tags_finops = {
    Proyecto       = "AndysMotors-Observabilidad"
    Entorno        = "Laboratorio"
    CentroDeCostos = "TI-Observabilidad"
    Responsable    = "Equipo-SRE"
    Incidente      = "INC-2026-1114"
    GestionadoPor  = "Terraform"
  }
}
