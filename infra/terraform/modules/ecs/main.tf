locals {
  services           = var.enable_services ? { for k, v in var.services : k => v if !contains(var.excluded_services, k) } : {}
  networked_services = { for k, v in local.services : k => v if v.port != null }
}

resource "aws_ecs_cluster" "this" {
  name = "${var.name_prefix}-${var.environment}"

  setting {
    name  = "containerInsights"
    value = "enabled"
  }
}

# Private DNS so the API / reconciliation worker can reach providers (or simulators) as
# http://<service>.<namespace>:8080 without hard-coded IPs.
resource "aws_service_discovery_private_dns_namespace" "this" {
  count       = var.enable_services ? 1 : 0
  name        = var.service_discovery_namespace
  description = "EntitleX service discovery (${var.environment})"
  vpc         = var.vpc_id
}

resource "aws_service_discovery_service" "service" {
  for_each = local.networked_services
  name     = each.key

  dns_config {
    namespace_id   = aws_service_discovery_private_dns_namespace.this[0].id
    routing_policy = "MULTIVALUE"

    dns_records {
      ttl  = 10
      type = "A"
    }
  }

  health_check_custom_config {}
}

resource "aws_cloudwatch_log_group" "ecs" {
  for_each          = toset(keys(local.services))
  name              = "/entitlex/${var.environment}/ecs/${each.key}"
  retention_in_days = var.log_retention_days
}

resource "aws_ecs_task_definition" "service" {
  for_each                 = local.services
  family                   = "${var.name_prefix}-${each.key}"
  requires_compatibilities = ["FARGATE"]
  network_mode             = "awsvpc"
  cpu                      = each.value.cpu
  memory                   = each.value.memory
  execution_role_arn       = var.execution_role_arn
  task_role_arn            = var.task_role_arn

  container_definitions = jsonencode([
    {
      name      = each.key
      image     = each.value.image
      essential = true
      # tini as PID 1: forwards SIGTERM for graceful shutdown and lets a crashed
      # dotnet process actually exit (PID 1 ignores SIGABRT) so ECS replaces the task.
      linuxParameters = { initProcessEnabled = true }
      portMappings = each.value.port != null ? [{
        containerPort = each.value.port
        hostPort      = each.value.port
        protocol      = "tcp"
      }] : []
      environment = [
        for name, value in merge(var.common_environment, each.value.environment) : { name = name, value = value }
      ]
      secrets = [
        for name, value_from in merge(var.common_secrets, each.value.secrets) : { name = name, valueFrom = value_from }
      ]
      logConfiguration = {
        logDriver = "awslogs"
        options = {
          awslogs-group         = aws_cloudwatch_log_group.ecs[each.key].name
          awslogs-region        = var.aws_region
          awslogs-stream-prefix = each.key
        }
      }
    }
  ])
}

resource "aws_ecs_service" "service" {
  for_each        = local.services
  name            = "${var.name_prefix}-${each.key}"
  cluster         = aws_ecs_cluster.this.id
  task_definition = aws_ecs_task_definition.service[each.key].arn
  desired_count   = each.value.desired_count
  launch_type     = "FARGATE"

  network_configuration {
    subnets          = var.private_subnet_ids
    security_groups  = [var.security_group_id]
    assign_public_ip = false
  }

  dynamic "service_registries" {
    for_each = contains(keys(local.networked_services), each.key) ? [1] : []
    content {
      registry_arn = aws_service_discovery_service.service[each.key].arn
    }
  }

  dynamic "load_balancer" {
    for_each = each.key == "api" && var.api_target_group_arn != "" ? [1] : []
    content {
      target_group_arn = var.api_target_group_arn
      container_name   = each.key
      container_port   = coalesce(each.value.port, var.api_container_port)
    }
  }

  lifecycle {
    ignore_changes = [desired_count]
  }
}

# One-shot EF Core migration task (no service). The deploy workflow runs it with
# `aws ecs run-task` inside the private subnets before new app images roll out.
resource "aws_cloudwatch_log_group" "migrate" {
  count             = var.enable_services && var.migrator_image != "" ? 1 : 0
  name              = "/entitlex/${var.environment}/ecs/migrate"
  retention_in_days = var.log_retention_days
}

resource "aws_ecs_task_definition" "migrate" {
  count                    = var.enable_services && var.migrator_image != "" ? 1 : 0
  family                   = "${var.name_prefix}-migrate"
  requires_compatibilities = ["FARGATE"]
  network_mode             = "awsvpc"
  cpu                      = 256
  memory                   = 512
  execution_role_arn       = var.execution_role_arn
  task_role_arn            = var.task_role_arn

  container_definitions = jsonencode([
    {
      name            = "migrate"
      image           = var.migrator_image
      essential       = true
      linuxParameters = { initProcessEnabled = true }
      secrets = [
        for name, value_from in var.migrator_secrets : { name = name, valueFrom = value_from }
      ]
      logConfiguration = {
        logDriver = "awslogs"
        options = {
          awslogs-group         = aws_cloudwatch_log_group.migrate[0].name
          awslogs-region        = var.aws_region
          awslogs-stream-prefix = "migrate"
        }
      }
    }
  ])
}
