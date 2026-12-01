# Non-secret Terraform inputs for the "production" GitHub Environment.
# Loaded by .github/workflows/deploy-aws.yml as -var-file. NEVER put secrets here —
# connection strings, Kafka credentials, provider API keys and metrics credentials
# live in Secrets Manager (entitlex/connection-strings, entitlex/kafka,
# entitlex/providers, entitlex/metrics).
# Image URIs and enable_ecs_services / enable_alb come from the workflow inputs.

environment            = "production"
aspnetcore_environment = "Production"
name_prefix            = "entitlex"

enable_nat_gateway      = true
enable_ecr              = true
enable_lambda_schedules = false

# --- Database ---------------------------------------------------------------
rds_instance_class          = "db.t4g.medium"
rds_allocated_storage_gb    = 100
rds_multi_az                = true
rds_backup_retention_period = 14

# --- Edge -------------------------------------------------------------------
enable_alb_https    = true
alb_certificate_arn = "" # REQUIRED: ACM certificate ARN for app_base_url's domain

# --- Identity (REQUIRED before enable_ecs_services=true) ---------------------
oidc_authority = "" # e.g. https://cognito-idp.us-east-1.amazonaws.com/<pool-id>
oidc_audience  = "entitlex-api"

# --- Messaging --------------------------------------------------------------
kafka_security_protocol = "SaslSsl" # Amazon MSK with SCRAM
kafka_sasl_mechanism    = "ScramSha512"

# --- Providers --------------------------------------------------------------
# Real vendors: set deploy_simulators = false and both base URLs.
deploy_simulators     = true
cloudshield_base_url  = ""
networkguard_base_url = ""

# --- Notifications / observability -------------------------------------------
ses_from_address = "" # REQUIRED: SES-verified sender on your domain
app_base_url     = "" # REQUIRED: e.g. https://entitlex.yourcompany.com
otlp_endpoint    = "" # ADOT collector endpoint; empty disables trace export

ecs_log_retention_days = 90
