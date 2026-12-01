variable "name_prefix" { type = string }
variable "environment" { type = string }
variable "aws_region" { type = string }
variable "vpc_id" { type = string }
variable "private_subnet_ids" { type = list(string) }
variable "security_group_id" { type = string }
variable "execution_role_arn" { type = string }
variable "task_role_arn" { type = string }
variable "enable_services" { type = bool }

variable "service_discovery_namespace" {
  description = "Private DNS namespace (Cloud Map) for service-to-service calls, e.g. entitlex.internal. Services with a port register as <name>.<namespace>."
  type        = string
}

variable "common_environment" {
  description = "Plain environment variables applied to every service (per-service values win)."
  type        = map(string)
  default     = {}
}

variable "common_secrets" {
  description = "Secrets Manager references (env var name => valueFrom) applied to every service."
  type        = map(string)
  default     = {}
}

variable "services" {
  description = "Map of ECS service definitions keyed by short name."
  type = map(object({
    image         = string
    cpu           = number
    memory        = number
    desired_count = number
    port          = optional(number)
    environment   = optional(map(string), {})
    secrets       = optional(map(string), {})
  }))
  default = {}
}

variable "excluded_services" {
  description = "Service keys from var.services to skip (e.g. simulators when real vendor endpoints are used)."
  type        = list(string)
  default     = []
}

variable "log_retention_days" {
  type    = number
  default = 14
}

variable "api_target_group_arn" {
  description = "Optional ALB target group ARN for the api service."
  type        = string
  default     = ""
}

variable "api_container_port" {
  type    = number
  default = 8080
}

variable "migrator_image" {
  description = "Image URI for the EF Core migration bundle (Dockerfile.migrator). Empty skips the migrate task definition."
  type        = string
  default     = ""
}

variable "migrator_secrets" {
  description = "Secrets for the migrate task (env var name => valueFrom)."
  type        = map(string)
  default     = {}
}
