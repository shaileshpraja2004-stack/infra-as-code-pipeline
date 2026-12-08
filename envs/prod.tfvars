environment = "prod"
vpc_cidr    = "10.30.0.0/16"

# Set to true to run tasks in private subnets behind a NAT gateway (about 1 USD/day extra).
enable_nat_gateway = false

# Placeholder image; the pipeline replaces it on every deploy.
container_image   = "public.ecr.aws/nginx/nginx:stable"
container_port    = 80
health_check_path = "/"

desired_count = 2
min_capacity  = 2
max_capacity  = 6
