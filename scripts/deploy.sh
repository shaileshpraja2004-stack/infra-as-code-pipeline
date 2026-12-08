#!/usr/bin/env bash
# Deploys a new image to an ECS service and rolls back automatically if the
# deployment is not healthy within the timeout.
# Usage: deploy.sh <cluster> <service> <image> <base-url> [timeout-seconds]
set -euo pipefail

CLUSTER="$1"
SERVICE="$2"
IMAGE="$3"
BASE_URL="$4"
TIMEOUT="${5:-300}"
REGION="${AWS_REGION:-ap-south-1}"

PREVIOUS_TD=$(aws ecs describe-services --cluster "$CLUSTER" --services "$SERVICE" \
  --region "$REGION" --query 'services[0].taskDefinition' --output text)
echo "Current task definition (rollback target): $PREVIOUS_TD"

aws ecs describe-task-definition --task-definition "$PREVIOUS_TD" --region "$REGION" \
  --query taskDefinition --output json > /tmp/current-td.json

jq --arg IMAGE "$IMAGE" '
  {family, taskRoleArn, executionRoleArn, networkMode, containerDefinitions,
   volumes, requiresCompatibilities, cpu, memory, runtimePlatform, ephemeralStorage}
  | .containerDefinitions[0].image = $IMAGE
  | with_entries(select(.value != null))
' /tmp/current-td.json > /tmp/new-td.json

NEW_TD=$(aws ecs register-task-definition --cli-input-json file:///tmp/new-td.json \
  --region "$REGION" --query 'taskDefinition.taskDefinitionArn' --output text)
echo "Registered new task definition: $NEW_TD"

aws ecs update-service --cluster "$CLUSTER" --service "$SERVICE" \
  --task-definition "$NEW_TD" --region "$REGION" > /dev/null

rollback() {
  echo "::error::Deployment unhealthy. Rolling back to $PREVIOUS_TD"
  aws ecs update-service --cluster "$CLUSTER" --service "$SERVICE" \
    --task-definition "$PREVIOUS_TD" --force-new-deployment --region "$REGION" > /dev/null
  aws ecs wait services-stable --cluster "$CLUSTER" --services "$SERVICE" --region "$REGION"
  echo "Rollback complete. Service is back on $PREVIOUS_TD"
  exit 1
}

DEADLINE=$(( $(date +%s) + TIMEOUT ))
while true; do
  STATE=$(aws ecs describe-services --cluster "$CLUSTER" --services "$SERVICE" --region "$REGION" \
    --query "services[0].deployments[?taskDefinition=='$NEW_TD'] | [0].rolloutState" --output text)
  echo "Rollout state: $STATE"
  if [ "$STATE" = "COMPLETED" ]; then
    break
  fi
  if [ "$STATE" = "FAILED" ]; then
    rollback
  fi
  if [ "$(date +%s)" -ge "$DEADLINE" ]; then
    echo "Timed out after ${TIMEOUT}s"
    rollback
  fi
  sleep 10
done

echo "Verifying $BASE_URL/health"
for i in 1 2 3; do
  CODE=$(curl -s -o /dev/null -w '%{http_code}' "$BASE_URL/health" || echo 000)
  echo "Health check $i: HTTP $CODE"
  if [ "$CODE" != "200" ]; then
    rollback
  fi
  sleep 5
done

echo "Deployment successful: $IMAGE"
