# Una sola EC2 con el entorno del caso + Prometheus/Grafana/node_exporter + CloudWatch Agent.
# Decision: una instancia porque el CloudWatch Agent solo lee los logs de su propia maquina
# (un agente alimenta un Log Group) y Prometheus scrapea por localhost sin depender de IPs.

data "aws_ami" "al2023" { # Amazon Linux 2023 mas reciente (trae el CloudWatch Agent en dnf)
  most_recent = true
  owners      = ["amazon"]
  filter {
    name   = "name"
    values = ["al2023-ami-2023.*-x86_64"]
  }
}

data "aws_vpc" "default" { default = true } # el Learner Lab trabaja sobre la VPC por defecto

data "aws_iam_instance_profile" "lab" { # en Academy no se pueden crear roles: se usa el existente
  name = "LabInstanceProfile"
}

resource "aws_security_group" "andys" {
  name        = "andys-motors-eft-sg"
  description = "Andys Motors EFT: HTTP, HTTPS, SSH y puertos de monitoreo"
  vpc_id      = data.aws_vpc.default.id

  ingress {
    description = "SSH (EC2 Instance Connect necesita 0.0.0.0/0)"
    from_port   = 22
    to_port     = 22
    protocol    = "tcp"
    cidr_blocks = ["0.0.0.0/0"]
  }
  ingress {
    description = "HTTP: sitio publico de Andys Motors via HAProxy"
    from_port   = 80
    to_port     = 80
    protocol    = "tcp"
    cidr_blocks = ["0.0.0.0/0"]
  }
  ingress {
    description = "HTTPS: sitio publico (preparado para TLS)"
    from_port   = 443
    to_port     = 443
    protocol    = "tcp"
    cidr_blocks = ["0.0.0.0/0"]
  }
  ingress {
    description = "Grafana"
    from_port   = 3000
    to_port     = 3000
    protocol    = "tcp"
    cidr_blocks = [var.admin_cidr]
  }
  ingress {
    description = "Prometheus: consultas y estado de los targets"
    from_port   = 9090
    to_port     = 9090
    protocol    = "tcp"
    cidr_blocks = [var.admin_cidr]
  }
  ingress {
    description = "HAProxy stats y metrics"
    from_port   = 8404
    to_port     = 8404
    protocol    = "tcp"
    cidr_blocks = [var.admin_cidr]
  }
  egress {
    description = "Salida a Internet: imagenes Docker, GitHub y APIs de AWS"
    from_port   = 0
    to_port     = 0
    protocol    = "-1"
    cidr_blocks = ["0.0.0.0/0"]
  }

  tags = { Name = "andys-motors-eft-sg" }
}

resource "aws_instance" "andys" {
  ami                    = data.aws_ami.al2023.id
  instance_type          = var.instance_type
  key_name               = var.key_name
  vpc_security_group_ids = [aws_security_group.andys.id]
  iam_instance_profile   = data.aws_iam_instance_profile.lab.name # LabRole: el agente y Grafana publican/leen sin llaves
  monitoring             = true                                   # metricas de EC2 cada 1 minuto (detailed monitoring)

  user_data = templatefile("${path.module}/user_data.sh.tftpl", {
    repo_caso      = var.repo_caso
    repo_monitoreo = var.repo_monitoreo
  })
  user_data_replace_on_change = true # si cambia el script, se recrea (user_data corre solo al primer arranque)

  root_block_device {
    volume_size = 30 # imagenes Docker + datos de Prometheus (retencion 2 GB)
    volume_type = "gp3"
    encrypted   = true
  }

  volume_tags = merge(local.tags_finops, { Name = "andys-motors-eft-disco" }) # default_tags no llega al disco raiz

  metadata_options {
    http_endpoint               = "enabled"
    http_tokens                 = "required" # IMDSv2 obligatorio
    http_put_response_hop_limit = 2          # permite que contenedores lleguen al IMDS
  }

  tags = { Name = "andys-motors-eft" }
}
