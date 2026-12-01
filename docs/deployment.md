# Deployment

EntitleX supports two footprints: **local Compose** (primary for development) and **optional AWS Terraform** (lab/staging packaging). Do not treat Terraform as required for day-to-day work.

## Compose vs AWS

| Concern | Local Compose | Optional AWS (`infra/terraform/`) |
|---------|---------------|-----------------------------------|
| Postgres | `postgres:16` `:5432` | RDS PostgreSQL (encrypted; password → Secrets Manager) |
| Kafka | Apache Kafka KRaft `:9092` | **Not provisioned** — bring your own bootstrap via Secrets Manager |
| SQS / SES | LocalStack `:4566` | Real SQS + SES modules |
| Email UI | Mailpit `:8025` | SES |
| Tracing / metrics | Jaeger, Prometheus, Grafana | CloudWatch logs/alarms; OTel → ADOT/X-Ray optional |
| App hosts | `dotnet run` / Vite | ECS Fargate (gated by `enable_ecs_services`) |
| Lambdas | Local run-once hosts | Lambda + EventBridge (gated) |
| Cost | Workstation only | See [infra/terraform/COST.md](../infra/terraform/COST.md) |

### Local path (recommended)

```bash
docker compose up -d
# then run API, simulators, workers, lambdas, frontend — see root README
```

Compose services: Keycloak, Postgres, Kafka, LocalStack, Mailpit, Jaeger, Prometheus, Grafana.  
App processes are **not** started by Compose by default.

### Optional AWS path

```bash
cd infra/terraform
cp terraform.tfvars.example terraform.tfvars   # non-secret values only
terraform init
terraform plan
# terraform apply   # only when you intend to spend AWS budget
```

Modules: VPC, RDS, SQS, SNS/SES, ECS, Lambda, EventBridge, IAM, Secrets Manager shells, CloudWatch, S3 audit. Details: [infra/terraform/README.md](../infra/terraform/README.md).

**Destroy idle labs** (`terraform destroy`). Prefer Compose for daily development. NAT Gateway is the largest idle cost driver — disable when private egress is unnecessary.

## Container images

Dockerfiles under `infra/docker/images/` (build from repo root). See [infra/docker/images/README.md](../infra/docker/images/README.md).

| Dockerfile | Targets |
|------------|---------|
| `Dockerfile.api` | EntitleX.Api |
| `Dockerfile.worker` | OutboxPublisher / FulfillmentWorker / ReconciliationWorker / NotificationService (build-args) |
| `Dockerfile.simulator` | CloudShield / NetworkGuard |
| `Dockerfile.lambda` | ApprovalReminder / ExpirationNotification |
| `Dockerfile.frontend` | Vite build + nginx |

CI builds a subset of images without pushing (see below).

## CORS and SPA hosting

- **CORS is Development-only** (`FrontendDev` origins `localhost:5173` / `127.0.0.1:5173`). Non-Development hosts do **not** register browser CORS policies.
- Production / Compose SPA assumes **same-origin** behind nginx (or ALB path routing): the browser talks to one origin; nginx serves the Vite build and proxies `/api` + `/health*` to the API. See `infra/docker/images/nginx-frontend.conf` (extend with `location /api/` → API upstream when co-hosting).
- The frontend container listens on **`:8080`** as the non-root `nginx` user (not `:80`). Map host/ALB target groups to **8080**; Vite dev still uses `:5173`.
- Cross-origin SPA + API in Production is intentionally unsupported without a new ADR.

## EF Core migrations (Production)

`Database:MigrateOnStartup` defaults to **`false`** in `appsettings.json` (Development sets it `true` for lab convenience).

Production / staging path:

1. Keep `Database:MigrateOnStartup=false` on API tasks.
2. Run migrations before rollout — on AWS the deploy workflow does this with the migrate ECS task (below). Manually:

```bash
dotnet ef database update \
  --project src/EntitleX.Infrastructure \
  --startup-project src/EntitleX.Api \
  --connection "$ENTITLEX_PLATFORM_CONNECTION_STRING"
```

3. Confirm readiness with `GET /health/ready` (status + dependency names only).

## Secrets

**Never commit secrets** (JWT signing keys, AWS access keys, connection-string passwords, SES credentials).

| Secret | Local | AWS |
|--------|-------|-----|
| `Oidc:Authority` / client secrets | Keycloak Compose (`admin`/`admin`, user `demo`) — lab only | Entra/Auth0/Cognito tenant; set `Oidc__*` via env / Secrets Manager (never commit) |
| `Jwt:SigningKey` / `Jwt__SigningKey` | Dev appsettings only when DevToken enabled (≥32 chars) | Not required when OIDC-only; DevToken must be off in Production |
| Connection strings | Compose defaults (`entitlex`/`entitlex`) | Compose from RDS secret → `entitlex/connection-strings` JSON |
| SQS/SES keys | LocalStack `test`/`test` | Task/Lambda IAM roles — no static keys in images |
| Kafka bootstrap | `localhost:9092` | Secret `entitlex/kafka` (MSK/self-managed not created by Terraform) |
| Grafana / Postgres / Keycloak Compose | `admin`/`admin`, `entitlex`/`entitlex` | Lab only; change for any shared environment |

LocalStack enables Secrets Manager in Compose but app code uses config/env locally.

## CI/CD

### Continuous integration — `.github/workflows/ci.yml`

Triggers: `push`, `pull_request` (concurrency cancel-in-progress).

| Job | What |
|-----|------|
| `build-test` | Restore, vulnerable-package audit (**fail** High+), Release build (`TreatWarningsAsErrors`), unit tests with XPlat coverage (soft Domain/Application floor), integration + API WebApplicationFactory + E2E scaffolding |
| `static-analysis` | Hard `dotnet format --verify-no-changes`, analyzer build, `terraform fmt -check` |
| `gitleaks` | OSS `gitleaks detect` + `.gitleaks.toml` lab allowlist |
| `frontend` | Node 22, `npm ci` (fallback `npm install`), oxlint, **Vitest** unit/a11y tests, `npm run build` |
| `docker-images` | Build API / worker / CloudShield / frontend (`push: false`); Trivy CRITICAL/HIGH (frontend OS: CRITICAL hard / HIGH soft); non-root + `HEALTHCHECK` |

Also: `.github/workflows/codeql.yml` (C# + JS/TS on `main` / PRs + weekly) and `.github/dependabot.yml` (NuGet, npm, Actions, Docker — weekly).

Integration tests use `DockerFact` — skip cleanly when Docker is unavailable.

### Manual AWS deploy — `.github/workflows/deploy-aws.yml`

`workflow_dispatch` only (environment protection recommended). OIDC → `AWS_DEPLOY_ROLE_ARN`. Plan by default; apply gated by input.

| Input | Default | Purpose |
|-------|---------|---------|
| `push_images` | `false` | Build/push API, all workers (outbox, fulfillment, results, reconciliation, notification), migrator, simulators to ECR |
| `image_tag` | commit SHA | Tag to push and deploy (re-deploy an existing tag without rebuilding) |
| `enable_ecs_services` | `false` | Create/update ECS services (+ run migrations on apply) |
| `enable_alb` | `false` | Public ALB (cost) + attach API target group when ECS is on |
| `apply` | `false` | Run migrations, then `terraform apply` |

GitHub Environment configuration:

| Kind | Name | Purpose |
|------|------|---------|
| Secret | `AWS_DEPLOY_ROLE_ARN` | OIDC deploy role |
| Variable | `AWS_REGION` | Region (default `us-east-1`) |
| Variable | `TF_STATE_BUCKET`, `TF_STATE_LOCK_TABLE` | S3 remote state + DynamoDB lock (state key `entitlex/<environment>/terraform.tfstate`) |
| File | `infra/terraform/environments/<environment>.tfvars` | Non-secret inputs (OIDC authority, domain, SES sender, Kafka protocol, sizing) |

Apply order when `apply=true` and `enable_ecs_services=true`:

1. Targeted apply of the migrate task definition (`Dockerfile.migrator` → self-contained EF bundle).
2. `scripts/aws-run-migrations.sh` runs it on Fargate in the private subnets; a non-zero exit stops the deploy.
3. Full `terraform plan` + `apply` rolls services to the new image tag.

Schema changes must stay backward compatible with the previous app version (expand → deploy → contract), because old tasks keep serving until the rollout finishes.

**First deploy:** run once with `enable_ecs_services=false` to create VPC/RDS/secrets, populate the secrets below, then run with `push_images=true`, `enable_ecs_services=true`, `apply=true`.

### Secrets Manager layout (ECS)

| Secret | JSON keys | Consumers |
|--------|-----------|-----------|
| `entitlex/connection-strings` | `EntitleXPlatform`, `CloudShield`, `NetworkGuard` | API, workers, migrate task; simulators |
| `entitlex/kafka` | `BootstrapServers` (+ `SaslUsername`, `SaslPassword` when `kafka_security_protocol` is SASL) | All services |
| `entitlex/providers` | `CloudShieldApiKey`, `NetworkGuardApiKey` | API + reconciliation (`Providers:*:ApiKey`), simulators (`SimulatorAuth:ApiKey`) |
| `entitlex/metrics` | `Username`, `Password` | API `/metrics` Basic auth |

ECS refuses to start a task when a referenced JSON key is missing, so populate every key before enabling services. Services reach simulators via Cloud Map (`http://cloudshield.entitlex.internal:8080/`); set `deploy_simulators=false` plus `cloudshield_base_url` / `networkguard_base_url` for real vendors.

### Kafka transport security

`Messaging:Kafka:SecurityProtocol` (`Plaintext` | `Ssl` | `SaslPlaintext` | `SaslSsl`) and `SaslMechanism` (`ScramSha512` for MSK) apply to every producer/consumer. Local Compose stays `Plaintext`; Terraform defaults to `SaslSsl` + `ScramSha512`.

### Reverse proxy / ALB

The API honours `X-Forwarded-For` / `X-Forwarded-Proto` from proxies in `ForwardedHeaders:KnownNetworks` (ECS sets the VPC CIDR), so HTTPS redirection and HSTS work behind TLS-terminating ALBs.

## EventBridge schedules (stub + Terraform)

Stub: `infra/eventbridge/schedules.stub.json`

| Rule | Schedule | Target |
|------|----------|--------|
| `entitlex-approval-reminder` | `rate(1 hour)` | ApprovalReminder |
| `entitlex-expiration-cloudshield` | `rate(24 hours)` | ExpirationNotification `{ providers: ["CloudShield"] }` |
| `entitlex-expiration-networkguard` | `rate(7 days)` | `{ providers: ["NetworkGuard"] }` |

Local hosts: [lambdas.md](lambdas.md).

## Cost pointer

Read **[infra/terraform/COST.md](../infra/terraform/COST.md)** before `terraform apply`. Guidance: tear down when idle; keep ECS/Lambda gated off until images and secrets exist; avoid NAT unless required.

## Staging checklist (ops)

Before pointing real users at a shared environment:

1. **OIDC:** `Oidc:Enabled=true`, non-empty `Oidc:Authority` + `Oidc:Audience`; DevToken off (`Jwt:EnableDevTokenEndpoint=false`).
2. **Secrets:** JWT (if any), connection strings, Kafka bootstrap from Secrets Manager / env — never Compose `admin`/`entitlex` defaults.
3. **Migrations:** `Database:MigrateOnStartup=false`; run `dotnet ef database update` (or migrate job) before traffic; confirm `GET /health/ready`.
4. **HTTPS:** Non-Development HSTS/headers path; terminate TLS at ALB/ingress.
5. **Simulators:** private network only + API keys; do not publish `:5081`/`:5082`.
6. **Frontend:** target group / publish port **8080**; same-origin nginx or ALB path routing.
7. **Smoke:** Keycloak (or IdP) login → SPA → create/approve one request with real roles.
8. **E2E (optional):** `ENTITLEX_E2E=1` + Compose for the 1000-item scenario harness when implemented.

## HA / DR

Lab defaults keep `rds_multi_az=false`. For a non-lab checklist see `infra/terraform/terraform.tfvars.staging.example` and the operator runbook **[runbooks/dr-rds.md](runbooks/dr-rds.md)** (RPO/RTO guidance, Multi-AZ enable steps, snapshot restore drill).
