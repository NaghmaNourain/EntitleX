output "cluster_name" { value = aws_ecs_cluster.this.name }
output "cluster_arn" { value = aws_ecs_cluster.this.arn }
output "migrate_task_family" {
  value       = try(aws_ecs_task_definition.migrate[0].family, "")
  description = "Task definition family for the one-shot migration task (empty when not created)."
}
