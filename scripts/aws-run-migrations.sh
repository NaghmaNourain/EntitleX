#!/usr/bin/env bash
# Run the one-shot EF Core migration task (infra/docker/images/Dockerfile.migrator) on ECS Fargate
# inside the private subnets, wait for it to finish, and fail if the bundle exits non-zero.
#
# Required env:
#   CLUSTER          ECS cluster name            (terraform output -raw ecs_cluster_name)
#   TASK_FAMILY      migrate task family         (terraform output -raw migrate_task_family)
#   SUBNETS          comma-separated subnet ids  (terraform output -json private_subnet_ids | jq -r 'join(",")')
#   SECURITY_GROUP   security group id           (terraform output -raw app_security_group_id)
# Optional:
#   AWS_REGION       defaults to the CLI's configured region
set -euo pipefail

: "${CLUSTER:?CLUSTER is required}"
: "${TASK_FAMILY:?TASK_FAMILY is required}"
: "${SUBNETS:?SUBNETS is required}"
: "${SECURITY_GROUP:?SECURITY_GROUP is required}"

echo "Starting migration task ${TASK_FAMILY} on cluster ${CLUSTER}..."
task_arn=$(aws ecs run-task \
  --cluster "${CLUSTER}" \
  --task-definition "${TASK_FAMILY}" \
  --launch-type FARGATE \
  --count 1 \
  --started-by "entitlex-deploy-migrate" \
  --network-configuration "awsvpcConfiguration={subnets=[${SUBNETS}],securityGroups=[${SECURITY_GROUP}],assignPublicIp=DISABLED}" \
  --query 'tasks[0].taskArn' \
  --output text)

if [[ -z "${task_arn}" || "${task_arn}" == "None" ]]; then
  echo "::error::Failed to start migration task (see run-task failures above)." >&2
  exit 1
fi

echo "Task: ${task_arn}"
echo "Waiting for the task to stop..."
aws ecs wait tasks-stopped --cluster "${CLUSTER}" --tasks "${task_arn}"

read -r exit_code stop_reason < <(aws ecs describe-tasks \
  --cluster "${CLUSTER}" \
  --tasks "${task_arn}" \
  --query 'tasks[0].[containers[0].exitCode, stoppedReason]' \
  --output text)

task_id="${task_arn##*/}"
log_group="$(aws ecs describe-task-definition --task-definition "${TASK_FAMILY}" \
  --query 'taskDefinition.containerDefinitions[0].logConfiguration.options."awslogs-group"' --output text)"

echo "---- migration logs (${log_group}, stream migrate/migrate/${task_id}) ----"
aws logs get-log-events \
  --log-group-name "${log_group}" \
  --log-stream-name "migrate/migrate/${task_id}" \
  --start-from-head \
  --query 'events[].message' \
  --output text 2>/dev/null | tr '\t' '\n' || echo "(logs unavailable)"
echo "-------------------------------------------------------------------------"

if [[ "${exit_code}" != "0" ]]; then
  echo "::error::Migration task failed (exit code: ${exit_code}, reason: ${stop_reason})." >&2
  exit 1
fi

echo "Migrations applied successfully."
