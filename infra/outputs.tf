output "instance_id" { value = aws_instance.andys.id }
output "ip_publica" { value = aws_instance.andys.public_ip }
output "sitio" { value = "http://${aws_instance.andys.public_ip}" }
output "grafana" { value = "http://${aws_instance.andys.public_ip}:3000" }
output "prometheus" { value = "http://${aws_instance.andys.public_ip}:9090/targets" }
output "ssh" { value = "ssh -i labsuser.pem ec2-user@${aws_instance.andys.public_ip}" }
