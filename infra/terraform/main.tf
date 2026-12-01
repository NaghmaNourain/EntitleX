locals {
  fulfillment_queue_name = "${var.name_prefix}-fulfillment"
  fulfillment_dlq_name   = "${var.name_prefix}-fulfillment-dlq"
  service_discovery_ns   = "${var.name_prefix}.internal"

  secret_arns     = module.secrets.secret_arns
  kafka_uses_sasl = startswith(lower(replace(var.kafka_security_protocol, "_", "")), "sasl")

  # --- Settings shared by every container -----------------------------------
  common_environment = merge(
    {
      ASPNETCORE_ENVIRONMENT               = var.aspnetcore_environment
      Messaging__Sqs__Region               = var.aws_region
      Messaging__Sqs__FulfillmentQueueName = local.fulfillment_queue_name
      Messaging__Sqs__FulfillmentDlqName   = local.fulfillment_dlq_name
      Messaging__Kafka__SecurityProtocol   = var.kafka_security_protocol
      OpenTelemetry__EnableTracing         = tostring(var.otlp_endpoint != "")
    },
    var.otlp_endpoint != "" ? { OpenTelemetry__OtlpEndpoint = var.otlp_endpoint } : {},
    local.kafka_uses_sasl ? { Messaging__Kafka__SaslMechanism = var.kafka_sasl_mechanism } : {}
  )

  common_secrets = merge(
    { Messaging__Kafka__BootstrapServers = "${local.secret_arns.kafka}:BootstrapServers::" },
    local.kafka_uses_sasl ? {
      Messaging__Kafka__SaslUsername = "${local.secret_arns.kafka}:SaslUsername::"
      Messaging__Kafka__SaslPassword = "${local.secret_arns.kafka}:SaslPassword::"
    } : {}
  )

  # --- Reusable fragments ---------------------------------------------------
  platform_db_secrets = {
    ConnectionStrings__EntitleXPlatform = "${local.secret_arns.connection_strings}:EntitleXPlatform::"
  }

  email_environment = {
    Email__Provider    = "Ses"
    Email__FromAddress = var.ses_from_address
    Email__AppBaseUrl  = var.app_base_url
    Email__Ses__Region = var.aws_region
  }

  provider_environment = {
    Providers__CloudShield__BaseUrl  = var.cloudshield_base_url != "" ? var.cloudshield_base_url : "http://cloudshield.${local.service_discovery_ns}:8080/"
    Providers__NetworkGuard__BaseUrl = var.networkguard_base_url != "" ? var.networkguard_base_url : "http://networkguard.${local.service_discovery_ns}:8080/"
  }

  provider_secrets = {
    Providers__CloudShield__ApiKey  = "${local.secret_arns.providers}:CloudShieldApiKey::"
    Providers__NetworkGuard__ApiKey = "${local.secret_arns.providers}:NetworkGuardApiKey::"
  }

  # --- Services -------------------------------------------------------------
  core_services = {
    api = {
      image         = var.container_image_api
      cpu           = 512
      memory        = 1024
      desired_count = var.ecs_desired_count_api
      port          = 8080
      environment = merge(local.email_environment, local.provider_environment, {
        Oidc__Enabled                      = "true"
        Oidc__Authority                    = var.oidc_authority
        Oidc__Audience                     = var.oidc_audience
        Jwt__EnableDevTokenEndpoint        = "false"
        Database__MigrateOnStartup         = "false"
        ForwardedHeaders__KnownNetworks__0 = var.vpc_cidr
        Messaging__Kafka__ClientId         = "entitlex-api"
      })
      secrets = merge(local.platform_db_secrets, local.provider_secrets, {
        Metrics__Username = "${local.secret_arns.metrics}:Username::"
        Metrics__Password = "${local.secret_arns.metrics}:Password::"
      })
    }
    outbox = {
      image         = var.container_image_outbox
      cpu           = 256
      memory        = 512
      desired_count = var.ecs_desired_count_workers
      environment   = { Messaging__Kafka__ClientId = "entitlex-outbox" }
      secrets       = local.platform_db_secrets
    }
    fulfillment = {
      image         = var.container_image_fulfillment
      cpu           = 512
      memory        = 1024
      desired_count = var.ecs_desired_count_workers
      environment   = { Messaging__Kafka__ClientId = "entitlex-fulfillment" }
      secrets       = local.platform_db_secrets
    }
    results = {
      image         = var.container_image_results
      cpu           = 256
      memory        = 512
      desired_count = var.ecs_desired_count_workers
      environment   = { Messaging__Kafka__ClientId = "entitlex-results" }
      secrets       = local.platform_db_secrets
    }
    reconciliation = {
      image         = var.container_image_reconciliation
      cpu           = 256
      memory        = 512
      desired_count = var.ecs_desired_count_workers
      environment   = merge(local.provider_environment, { Messaging__Kafka__ClientId = "entitlex-reconciliation" })
      secrets       = merge(local.platform_db_secrets, local.provider_secrets)
    }
    notification = {
      image         = var.container_image_notification
      cpu           = 256
      memory        = 512
      desired_count = var.ecs_desired_count_workers
      environment   = merge(local.email_environment, { Messaging__Kafka__ClientId = "entitlex-notification" })
      secrets       = {}
    }
  }

  # Lab stand-ins for the vendor APIs. Private network only (no ALB); own databases.
  simulator_services = {
    cloudshield = {
      image         = var.container_image_cloudshield
      cpu           = 256
      memory        = 512
      desired_count = 1
      port          = 8080
      environment   = { Database__MigrateOnStartup = "true", Messaging__Kafka__ClientId = "cloudshield" }
      secrets = {
        ConnectionStrings__CloudShield = "${local.secret_arns.connection_strings}:CloudShield::"
        SimulatorAuth__ApiKey          = "${local.secret_arns.providers}:CloudShieldApiKey::"
      }
    }
    networkguard = {
      image         = var.container_image_networkguard
      cpu           = 256
      memory        = 512
      desired_count = 1
      port          = 8080
      environment   = { Database__MigrateOnStartup = "true", Messaging__Kafka__ClientId = "networkguard" }
      secrets = {
        ConnectionStrings__NetworkGuard = "${local.secret_arns.connection_strings}:NetworkGuard::"
        SimulatorAuth__ApiKey           = "${local.secret_arns.providers}:NetworkGuardApiKey::"
      }
    }
  }

  # Pass the full set; the ECS module (typed input) filters by enable flag / exclusions.
  # Avoids `cond ? merge(objects) : {}`, which fails on inconsistent object types.
  all_services          = merge(local.core_services, local.simulator_services)
  excluded_services     = var.deploy_simulators ? [] : keys(local.simulator_services)
  enabled_service_names = var.enable_ecs_services ? [for name in keys(local.all_services) : name if !contains(local.excluded_services, name)] : []
}

# Fail the plan early instead of letting ECS tasks crash-loop on missing config.
resource "terraform_data" "ecs_preconditions" {
  count = var.enable_ecs_services ? 1 : 0

  lifecycle {
    precondition {
      condition     = var.oidc_authority != ""
      error_message = "oidc_authority is required when enable_ecs_services=true (the API refuses to start in Production without OIDC)."
    }
    precondition {
      condition     = alltrue([for name in local.enabled_service_names : local.all_services[name].image != ""])
      error_message = "Every enabled ECS service needs a container image (container_image_* variables). Push images first."
    }
    precondition {
      condition     = var.ses_from_address != "" && var.app_base_url != ""
      error_message = "ses_from_address and app_base_url are required when enable_ecs_services=true."
    }
    precondition {
      condition     = var.deploy_simulators || (var.cloudshield_base_url != "" && var.networkguard_base_url != "")
      error_message = "Set cloudshield_base_url and networkguard_base_url when deploy_simulators=false."
    }
  }
}

module "vpc" {
  source             = "./modules/vpc"
  name_prefix        = var.name_prefix
  cidr_block         = var.vpc_cidr
  availability_zones = var.availability_zones
  enable_nat_gateway = var.enable_nat_gateway
}

# Shared app security group — created before RDS/ECS to avoid cycles.
resource "aws_security_group" "app" {
  name        = "${var.name_prefix}-app"
  description = "EntitleX ECS tasks and Lambdas"
  vpc_id      = module.vpc.vpc_id

  ingress {
    description = "HTTP within VPC"
    from_port   = 8080
    to_port     = 8080
    protocol    = "tcp"
    cidr_blocks = [var.vpc_cidr]
  }

  egress {
    from_port   = 0
    to_port     = 0
    protocol    = "-1"
    cidr_blocks = ["0.0.0.0/0"]
  }

  tags = { Name = "${var.name_prefix}-app" }
}

resource "aws_security_group_rule" "app_from_alb" {
  count                    = var.enable_alb ? 1 : 0
  type                     = "ingress"
  from_port                = 8080
  to_port                  = 8080
  protocol                 = "tcp"
  security_group_id        = aws_security_group.app.id
  source_security_group_id = module.alb.alb_security_group_id
  description              = "API from ALB"
}

module "ecr" {
  source      = "./modules/ecr"
  name_prefix = var.name_prefix
  environment = var.environment
  enable      = var.enable_ecr
}

module "alb" {
  source            = "./modules/alb"
  name_prefix       = var.name_prefix
  environment       = var.environment
  enable            = var.enable_alb
  enable_https      = var.enable_alb_https
  certificate_arn   = var.alb_certificate_arn
  vpc_id            = module.vpc.vpc_id
  public_subnet_ids = module.vpc.public_subnet_ids
}

module "rds" {
  source                  = "./modules/rds"
  name_prefix             = var.name_prefix
  environment             = var.environment
  vpc_id                  = module.vpc.vpc_id
  subnet_ids              = module.vpc.private_subnet_ids
  ecs_security_group_id   = aws_security_group.app.id
  instance_class          = var.rds_instance_class
  allocated_storage_gb    = var.rds_allocated_storage_gb
  multi_az                = var.rds_multi_az
  backup_retention_period = var.rds_backup_retention_period
}

module "sqs" {
  source      = "./modules/sqs"
  name_prefix = var.name_prefix
}

module "messaging" {
  source           = "./modules/messaging"
  name_prefix      = var.name_prefix
  ses_from_address = var.ses_from_address
}

module "s3_audit" {
  source        = "./modules/s3_audit"
  name_prefix   = var.name_prefix
  force_destroy = var.environment == "lab"
}

module "secrets" {
  source                     = "./modules/secrets"
  name_prefix                = var.name_prefix
  jwt_signing_key_secret_arn = var.jwt_signing_key_secret_arn
  rds_master_secret_arn      = module.rds.master_secret_arn
}

module "iam" {
  source                = "./modules/iam"
  name_prefix           = var.name_prefix
  secret_arns           = values(module.secrets.secret_arns)
  fulfillment_queue_arn = module.sqs.fulfillment_queue_arn
  fulfillment_dlq_arn   = module.sqs.fulfillment_dlq_arn
  audit_bucket_arn      = module.s3_audit.bucket_arn
  ses_identity_arn      = module.messaging.ses_from_identity_arn
}

module "cloudwatch" {
  source                 = "./modules/cloudwatch"
  name_prefix            = var.name_prefix
  environment            = var.environment
  aws_region             = var.aws_region
  service_names          = ["api", "outbox", "fulfillment", "results", "reconciliation", "notification", "cloudshield", "networkguard", "lambda"]
  alarm_topic_arn        = module.messaging.alarm_topic_arn
  fulfillment_queue_name = local.fulfillment_queue_name
  fulfillment_dlq_name   = local.fulfillment_dlq_name
}

module "ecs" {
  source                      = "./modules/ecs"
  name_prefix                 = var.name_prefix
  environment                 = var.environment
  aws_region                  = var.aws_region
  vpc_id                      = module.vpc.vpc_id
  private_subnet_ids          = module.vpc.private_subnet_ids
  security_group_id           = aws_security_group.app.id
  execution_role_arn          = module.iam.ecs_task_execution_role_arn
  task_role_arn               = module.iam.ecs_task_role_arn
  enable_services             = var.enable_ecs_services
  service_discovery_namespace = local.service_discovery_ns
  services                    = local.all_services
  excluded_services           = local.excluded_services
  common_environment          = local.common_environment
  common_secrets              = local.common_secrets
  log_retention_days          = var.ecs_log_retention_days
  migrator_image              = var.container_image_migrator
  migrator_secrets            = local.platform_db_secrets
  api_target_group_arn        = var.enable_alb && var.enable_ecs_services ? module.alb.api_target_group_arn : ""

  depends_on = [terraform_data.ecs_preconditions]
}

module "lambda" {
  source                               = "./modules/lambda"
  name_prefix                          = var.name_prefix
  environment                          = var.environment
  aspnetcore_environment               = var.aspnetcore_environment
  enable                               = var.enable_lambda_schedules
  lambda_role_arn                      = module.iam.lambda_role_arn
  subnet_ids                           = module.vpc.private_subnet_ids
  security_group_id                    = aws_security_group.app.id
  ses_from_address                     = var.ses_from_address
  app_base_url                         = var.app_base_url
  approval_reminder_package_path       = var.lambda_approval_reminder_package_path
  expiration_notification_package_path = var.lambda_expiration_notification_package_path
}

module "eventbridge" {
  source                      = "./modules/eventbridge"
  name_prefix                 = var.name_prefix
  approval_reminder_arn       = module.lambda.approval_reminder_arn
  expiration_notification_arn = module.lambda.expiration_notification_arn
}
