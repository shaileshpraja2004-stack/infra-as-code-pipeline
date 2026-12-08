environment        = "dev"
vpc_cidr           = "10.10.0.0/16"
enable_nat_gateway = false

# First deploy uses a public placeholder image; the pipeline replaces it later.
container_image = "public.ecr.aws/nginx/nginx:stable"
container_port  = 80

desired_count     = 2
min_capacity      = 2
max_capacity      = 6
health_check_path = "/"
