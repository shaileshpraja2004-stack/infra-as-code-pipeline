# infra-as-code-pipeline

Zero-touch deployments on AWS: Terraform modules with remote state, a GitHub Actions CI/CD pipeline, and ECS Fargate with automatic rollback.

**Problem:** manual SSH deployments caused outages (one typo took a site down for 2 hours). **Goal:** tested code flows from a pull request to production without a human touching a server, and a bad release is rolled back automatically.

> The demo environments were destroyed after testing to avoid AWS charges. The screenshots below show the verified runs.

## Architecture

~~mermaid
flowchart LR
    users(["Users"]) --> alb["Application Load Balancer (public subnets, port 80)"]
    subgraph vpc["VPC (one per environment)"]
        alb --> tasks["ECS Fargate service (min 2, max 6 tasks)"]
    end
    ecr[("ECR repository")] -. image .-> tasks
    tasks --> logs[("CloudWatch Logs")]
    scaling["Auto Scaling (CPU target 60%)"] -. scales .-> tasks
    ssm["SSM Parameter Store (secrets)"] -. read .-> tasks
~~

Each environment is a Terraform workspace: same code, different tfvars and its own state in S3.

| Environment | VPC CIDR | Notes |
|---|---|---|
| dev | 10.10.0.0/16 | Used to validate the modules |
| staging | 10.20.0.0/16 | Receives every pull request build |
| prod | 10.30.0.0/16 | Deployed only after manual approval |

## Repository layout

~~text
.
├── bootstrap/            S3 bucket + DynamoDB table for remote state
├── modules/
│   ├── networking/       VPC, subnets, route tables, optional NAT gateway
│   ├── security/         security groups, ECS IAM roles
│   ├── compute/          ECR, ALB, ECS Fargate, auto-scaling
│   └── monitoring/       CloudWatch log group
├── envs/                 root module plus dev/staging/prod tfvars
├── app/                  sample app, unit tests, Dockerfile
├── scripts/deploy.sh     deploy, health validation and rollback
└── .github/workflows/    CI/CD pipeline
~~

## CI/CD pipeline flow

~~mermaid
flowchart LR
    pr["Pull request or push to main"] --> lint["Lint: fmt, validate, tflint"]
    pr --> test["Unit tests"]
    lint --> build["Build image, push to ECR"]
    test --> build
    build --> stg["Deploy to staging"]
    stg --> h1{"Healthy within 5 min?"}
    h1 -->|no| rb1["Automatic rollback, pipeline fails"]
    h1 -->|"yes, on push to main"| gate["Manual approval (GitHub Environment: production)"]
    gate --> prod["Promote same image to prod ECR and deploy"]
    prod --> h2{"Healthy within 5 min?"}
    h2 -->|no| rb2["Automatic rollback, pipeline fails"]
    h2 -->|yes| ok["Release complete"]
~~

- **Pull request:** lint, test, build, push to ECR, deploy to **staging**.
- **Merge to main:** the same steps, then the `production` job waits for a reviewer to approve before it deploys.
- **Build once, promote:** the image built for staging is copied to the prod ECR repository and deployed unchanged. Tags are `<commit>-<run number>`, so a tag is never overwritten.
- **Docs-only changes** (`*.md`, `docs/**`) do not trigger a deployment.

## Rollback

Two layers protect every deployment:

1. **ECS deployment circuit breaker** with rollback enabled stops a release whose tasks keep failing.
2. **`scripts/deploy.sh`** remembers the current task definition, registers the new one, polls the rollout for up to 5 minutes, then calls `/health` three times. If anything fails, it points the service back to the previous task definition and exits non-zero so the pipeline fails.

Users see no downtime during a bad release: `minimum_healthy_percent = 100` keeps the old tasks serving traffic until the new ones are healthy.

**Tested on purpose:** the workflow has a manual `break_health` option that builds an image whose `/health` returns 500. The staging deploy failed, the log showed the rollback, and staging kept serving the previous version with HTTP 200.

## Setup

1. Install Terraform (1.5 or newer), AWS CLI v2, Git and Docker. Run `aws configure` with an admin-capable IAM user.
2. Create the state backend:

~~bash
cd bootstrap
terraform init
terraform apply
~~

3. Put your bucket name (printed by the bootstrap output) in `envs/backend.tf`.
4. Create the environments:

~~bash
cd ../envs
terraform init
terraform workspace new staging
terraform apply -var-file=staging.tfvars
terraform workspace new prod
terraform apply -var-file=prod.tfvars
~~

5. Create an IAM user for the pipeline with only these permissions: ECR push and pull on `iac-pipeline-*` repositories, `ecs:RegisterTaskDefinition`, `ecs:UpdateService`, `ecs:Describe*`, `elasticloadbalancing:DescribeLoadBalancers`, and `iam:PassRole` limited to the ECS task roles.
6. In GitHub add the repository secrets `AWS_ACCESS_KEY_ID` and `AWS_SECRET_ACCESS_KEY`. No secret is stored in code.
7. In GitHub create an Environment named `production` and add yourself under **Required reviewers**. This is the approval gate.
8. Open a pull request to see the staging deployment, then merge and approve to reach production.

## Runbook

**1. A deployment failed and rolled back automatically.** The service is already on the previous version. Open the failed job log and look for `Rolling back`. Read the app logs in the CloudWatch log group `/ecs/iac-pipeline-<env>`, fix the cause, and push again. Verify with `curl http://<alb-dns>/health`.

**2. A bad release is found later and needs a manual rollback.**

~~bash
aws ecs list-task-definitions --family-prefix iac-pipeline-prod --sort DESC --max-items 5 --region ap-south-1
aws ecs update-service --cluster iac-pipeline-prod-cluster --service iac-pipeline-prod-service \
  --task-definition <previous-task-definition-arn> --region ap-south-1
aws ecs wait services-stable --cluster iac-pipeline-prod-cluster --services iac-pipeline-prod-service --region ap-south-1
~~

**3. The site returns 503.** No healthy targets. Check recent service events and target health:

~~bash
aws ecs describe-services --cluster iac-pipeline-prod-cluster --services iac-pipeline-prod-service \
  --query 'services[0].events[:5]' --region ap-south-1
aws elbv2 describe-target-health --target-group-arn <target-group-arn> --region ap-south-1
~~

Usual causes: the `/health` check is failing, the container crashes on start (read the logs), or the security group blocks the ALB.

**4. Tasks stop with `CannotPullContainerError`.** The image tag is missing in ECR, or the task has no route to ECR. Check `aws ecr describe-images --repository-name iac-pipeline-prod` and the `assign_public_ip` and `enable_nat_gateway` settings.

**5. Terraform says the state is locked.** Make sure nobody is running an apply, then run `terraform force-unlock <LOCK_ID>`.

**6. The pipeline fails at the AWS login step.** The deployer keys are wrong or rotated. Create a new access key for the pipeline IAM user, update both GitHub secrets, and delete the old key.

**7. Wrong environment risk.** Run `terraform workspace show` before every apply or destroy.

**8. Auto-scaling does not react.** Check `aws application-autoscaling describe-scaling-activities --service-namespace ecs --resource-id service/<cluster>/<service>` and confirm `max_capacity` has not been reached.

## Cost estimate

Approximate on-demand prices in ap-south-1 (Mumbai). Verify with the AWS Pricing Calculator before relying on them.

| Resource (per environment) | Monthly cost |
|---|---|
| Application Load Balancer | about $18 |
| Fargate: 2 tasks x 0.25 vCPU / 0.5 GB | about $20 |
| Public IPv4 addresses (2 on the ALB, 2 on tasks) | about $15 |
| CloudWatch Logs, ECR, data transfer | about $2 |
| **Total without NAT gateway** | **about $55** |

- A NAT gateway (optional, intended for prod) adds about $41 plus data transfer, and removes the public IPs on tasks.
- Terraform state (S3 + DynamoDB) is under $1 in total.
- Three environments cost about $165 a month; dev and staging can be destroyed when not in use.
- Scaling to the maximum of 6 tasks adds about $40 per environment while the load lasts.

## Design decisions and known limitations

- Subnet CIDRs are derived from `vpc_cidr` with `cidrsubnet()`, so every environment only needs one network value.
- NAT is optional. Without it, tasks get a public IP but their security group accepts traffic only from the ALB.
- The pipeline uses a dedicated least-privilege IAM user, not an admin key.
- Terraform ignores `task_definition` and `desired_count` on the ECS service, because the pipeline and auto-scaling own them.
- Limitations: HTTP only (no HTTPS or custom domain), the container runs as root on port 80, the backend still uses `dynamodb_table` (Terraform now recommends `use_lockfile`), and OIDC would be better than static access keys.
- Stretch goals not done: plan comments on PRs, Trivy and tfsec scans, Slack alerts, infracost.

## Screenshots

![Green pipeline](docs/screenshots/01-pipeline-green.png)
![Production approval](docs/screenshots/02-approval.png)
![Rollback in the logs](docs/screenshots/03-rollback-logs.png)
![Production app](docs/screenshots/04-prod-app.png)
