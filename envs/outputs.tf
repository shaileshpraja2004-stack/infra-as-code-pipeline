output "alb_dns_name" {
  description = "Public DNS name of the ALB (open this in the browser)"
  value       = module.compute.alb_dns_name
}

output "ecr_repository_url" {
  description = "URL of the ECR repository"
  value       = module.compute.ecr_repository_url
}

output "ecr_repository_name" {
  description = "Name of the ECR repository"
  value       = module.compute.ecr_repository_name
}

output "cluster_name" {
  description = "Name of the ECS cluster"
  value       = module.compute.cluster_name
}

output "service_name" {
  description = "Name of the ECS service"
  value       = module.compute.service_name
}

output "task_definition_family" {
  description = "Family name of the ECS task definition"
  value       = module.compute.task_definition_family
}

output "log_group_name" {
  description = "CloudWatch log group name"
  value       = module.monitoring.log_group_name
}
