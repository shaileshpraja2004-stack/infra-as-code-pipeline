module "networking" {
  source = "../modules/networking"

  project_name       = var.project_name
  environment        = var.environment
  vpc_cidr           = var.vpc_cidr
  enable_nat_gateway = var.enable_nat_gateway
}

module "security" {
  source = "../modules/security"

  project_name   = var.project_name
  environment    = var.environment
  vpc_id         = module.networking.vpc_id
  container_port = var.container_port
}

module "monitoring" {
  source = "../modules/monitoring"

  project_name       = var.project_name
  environment        = var.environment
  log_retention_days = var.log_retention_days
}

module "compute" {
  source = "../modules/compute"

  project_name = var.project_name
  environment  = var.environment

  vpc_id            = module.networking.vpc_id
  public_subnet_ids = module.networking.public_subnet_ids

  # With a NAT gateway, tasks run in private subnets with no public IP.
  # Without it (dev/staging), tasks run in public subnets with a public IP,
  # but the ECS security group still only accepts traffic from the ALB.
  task_subnet_ids  = var.enable_nat_gateway ? module.networking.private_subnet_ids : module.networking.public_subnet_ids
  assign_public_ip = !var.enable_nat_gateway

  alb_security_group_id = module.security.alb_security_group_id
  ecs_security_group_id = module.security.ecs_security_group_id
  execution_role_arn    = module.security.ecs_execution_role_arn
  task_role_arn         = module.security.ecs_task_role_arn

  log_group_name    = module.monitoring.log_group_name
  container_image   = var.container_image
  container_port    = var.container_port
  health_check_path = var.health_check_path

  cpu           = var.cpu
  memory        = var.memory
  desired_count = var.desired_count
  min_capacity  = var.min_capacity
  max_capacity  = var.max_capacity
}
