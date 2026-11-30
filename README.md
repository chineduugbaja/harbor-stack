# orders-platform

Two small services, `orders-api` (Python/Django + MySQL) and `notify-svc` (Node.js), run on
**AWS ECS Fargate** behind an **HTTPS Application Load Balancer**, with **RDS MySQL** in
private subnets. Everything is defined in Terraform and shipped by **GitHub Actions**
(Bitbucket Pipelines is also wired up): images are built once, deployed to staging, then
promoted to production after a manual approval. Rollback is documented and tested.

```
apps/                       services + Dockerfiles
  orders-api/               Django: GET /health, GET /orders (MySQL), GET /orders/health/db
  notify-svc/               Node:   GET /health, GET /notify; one JSON log line per request
infra/
  bootstrap/                one-time per AWS account: state bucket, ECR, GitHub/Bitbucket OIDC + CI roles
  modules/                  network · alb · database · ecs-service (reusable)
  live/                     the environment root module (one codebase)
  environments/             staging|production .tfvars + .backend.hcl (the only per-env differences)
scripts/                    deploy · rollback · verify-release · smoke-test · run-oneoff · tests
.github/workflows/          CI/CD (GitHub Actions)
bitbucket-pipelines.yml     CI/CD (Bitbucket Pipelines — same stages)
docker-compose.yml          local stack (both services + MySQL + nginx edge mimicking the ALB)
RUNBOOK.md                  alarms, rollback, point-in-time restore, secret rotation
```

---

## Architecture

```
                                   Internet
                                      │  HTTPS 443 (HTTP 80 → 301)
                          ┌───────────▼───────────┐   ACM certificate (DNS-validated)
                          │ Route 53  api.<domain>│   TLS 1.3/1.2 policy
                          └───────────┬───────────┘
 VPC 10.x.0.0/16 ─────────────────────┼─────────────────────────────────────────────────
                                      │
  public subnets     ┌────────────────▼────────────────┐
  (AZ a, AZ b)       │   Application Load Balancer     │  SG: 80/443 from internet,
                     │  /orders, /orders/*  → orders   │      egress only to task SGs
                     │  /notify, /notify/*  → notify   │
                     │  anything else       → 404      │
                     └───────┬─────────────────┬───────┘
                             │ :8000           │ :3000
  private app        ┌───────▼───────┐ ┌───────▼───────┐   ECS Fargate, ≥1 task per AZ in prod
  subnets            │  orders-api   │ │  notify-svc   │   read-only rootfs, non-root, caps dropped
  (AZ a, AZ b)       │ Django/gunicorn│ │  Node.js     │   autoscaling on CPU
                     └───┬───────┬───┘ └───────┬───────┘
                         │ 3306  │ 443 (VPC endpoints: ECR, Logs, Secrets Manager; S3 gateway)
                         │       └─────────────┴──────────▶ no NAT, no internet egress
  private data   ┌───────▼─────────────────────┐
  subnets        │ RDS MySQL 8.4 (Multi-AZ prod)│  SG: 3306 from orders-api SG only
  (AZ a, AZ b)   │ encrypted (KMS), TLS required│  no route out of the VPC at all
                 │ PITR 35 days (prod)          │
                 └──────────────────────────────┘

 Secrets Manager ──(ECS injects at task start)──▶ DB_USER/DB_PASSWORD (orders_app) · DB_ADMIN_* (bootstrap) · DJANGO_SECRET_KEY
 CloudWatch: logs per service · 5xx-rate / CPU / unhealthy-target alarms · dashboard · SNS
```

**CI/CD flow**

```
 PR ──▶ lint+test (orders vs MySQL, notify) · terraform fmt/validate · checkov · shellcheck
        · rollback-script tests · docker build + hadolint + trivy ──▶ terraform plan (stg + prod, read-only)

 main ─▶ same checks ─▶ build, scan, push  orders-api:<sha>, notify-svc:<sha>  (ECR, immutable tags)
                    ─▶ deploy staging   (terraform apply → wait steady → verify revision → smoke tests)
                    ─▶ plan production  (saved plan + text artifact for the approver)
                    ─▶ ⏸ manual approval ─▶ apply THAT plan to production → verify → smoke tests

 Actions → Rollback workflow  (environment + optional image_tag, mode=terraform|fast)
```

---

## Run locally

Requires Docker with Compose v2.

```bash
docker compose up --build          # or: make up
curl localhost:8080/orders         # via nginx edge (same path routing as the ALB)
curl localhost:8080/notify
curl localhost:8000/health         # orders-api directly
curl localhost:3000/health         # notify-svc directly
docker compose logs -f notify-svc  # one JSON line per request
```

On start, orders-api runs its migrations under a MySQL advisory lock and seeds three demo
orders (`SEED_DEMO_DATA=true`, local only). The compose file applies the same hardening as
production: read-only root filesystem, all capabilities dropped, `no-new-privileges`, and
ports bound to 127.0.0.1.

Tests without Docker: `make test` (Django on SQLite, node:test, deploy/rollback script
tests) and `make lint`.

---

## Deploy

### One-time setup

1. **Bootstrap each AWS account** (`infra/bootstrap`). This creates the versioned,
   encrypted state bucket, the ECR repositories (in one account only), the CI OIDC
   provider(s) and three kinds of role: `orders-ci-plan` (read-only), `orders-ci-publish`
   (ECR push) and `orders-deploy-<env>`, which **only a job running in that GitHub
   Environment (or Bitbucket deployment environment) can assume**.
   ```bash
   cd infra/bootstrap
   cp terraform.tfvars.example terraform.tfvars   # set github_repository=OWNER/NAME (and/or Bitbucket UUIDs)
   terraform init && terraform apply
   # then uncomment the backend block in versions.tf and: terraform init -migrate-state
   ```
2. **Fill in** `infra/environments/<env>.tfvars` (account ID, domain, Route 53 zone) and
   `<env>.backend.hcl` (bucket name from the bootstrap output).
3. **Lock provider versions** and commit the lock file:
   `cd infra/live && terraform init -backend=false && terraform providers lock -platform=linux_amd64 -platform=darwin_arm64`.
4. **GitHub settings.** Create Environments `staging` and `production`. On *production*,
   add required reviewers (that is the manual approval gate). Add these variables
   (role ARNs come from the bootstrap `ci_role_arns` output):

   | Scope | Variable |
   |---|---|
   | Repository | `AWS_REGION`, `ECR_REGISTRY` (`<acct>.dkr.ecr.eu-west-2.amazonaws.com`), `AWS_PUBLISH_ROLE_ARN`, `AWS_PLAN_ROLE_ARN_STAGING`, `AWS_PLAN_ROLE_ARN_PRODUCTION` |
   | Environment: staging | `AWS_DEPLOY_ROLE_ARN` |
   | Environment: production | `AWS_DEPLOY_ROLE_ARN`, `ECR_REGISTRY_ID` (when ECR lives in the staging account) |

   No AWS access keys are stored anywhere: every job exchanges its GitHub OIDC token
   for a role session of at most 1 hour. (`bitbucket-pipelines.yml` is kept as an
   equivalent alternative if you prefer Bitbucket.)

### Day to day

Open a PR, review the checks and the `tfplan-txt` artifact, then merge. The workflow
deploys the commit SHA to staging. The *plan: production* job uploads the exact
production plan. Read the plan artifact, then approve the *production* environment
deployment when GitHub prompts. If production changed between plan and approval,
Terraform refuses the stale plan and nothing is applied.

Locally, with credentials: `make plan ENV=staging`, `make deploy ENV=staging TAG=<sha>`.

**Every deploy goes through Terraform** (`image_tag` is a variable), so state always
describes what is running. Each deploy:

1. `terraform apply` registers new task definitions. ECS does a rolling update (200% max,
   100% min healthy) and the apply waits for steady state.
2. `verify-release.sh` checks that each service is running *the revision just registered*,
   not one ECS rolled back to automatically.
3. `smoke-test.sh` goes through the public ALB: `/orders` (app + DB),
   `/orders/health/db`, `/notify`, `/notify/health`, and a 404 for unknown paths.

### Rollback

| Layer | How | Time |
|---|---|---|
| Automatic | ECS **circuit breaker** (tasks never healthy) and **alarm-based rollback** on the service's 5xx-rate alarm (healthy but failing) | ~2–5 min, no human |
| Standard | Actions → **Rollback** workflow (or `scripts/rollback.sh <env> [sha]`): finds the previous release from task-definition history, checks the images exist, redeploys that tag **through Terraform** with full verification and smoke tests | ~3–6 min |
| Break-glass | Same with `mode=fast` / `--fast`: `aws ecs update-service` to the previous revision when Terraform can't run | ~2–3 min |

Old task-definition revisions are kept (`skip_destroy`), ECR keeps the last 50 images per
repo, and tags are immutable. Together they make "the previous version" well defined and
trustworthy. The logic is covered by `scripts/tests/test_scripts.sh`, which runs the real
scripts against fake `aws`/`terraform`/`curl` binaries: previous-release detection, missing
images, `--fast`, and catching an automatic ECS rollback. See [RUNBOOK.md](RUNBOOK.md#2-rolling-back-a-bad-release),
including the rule that migrations must be backward compatible.

---

## Environments: one codebase, two configurations

`infra/live` is the only root module. An environment is just a `.tfvars` plus a
`.backend.hcl` (separate state files, ideally separate AWS accounts; `allowed_account_ids`
stops a config being applied to the wrong account).

| | staging | production |
|---|---|---|
| Tasks (orders / notify) | 1–2 × 0.25 vCPU / 0.5 GB each | 2–6 × 0.5 vCPU / 1 GB, 2–4 × 0.25 / 0.5 |
| RDS | db.t4g.micro, Single-AZ, 3-day PITR, no deletion protection | db.t4g.small, **Multi-AZ**, **35-day PITR**, deletion protection, final snapshot |
| Interface endpoints | ENI in 1 AZ (cheaper) | ENI in both AZs |
| ALB | no access logs | access logs to S3 (90 days), deletion protection |
| Log retention | 14 days | 90 days |
| ECS Exec (shells) | allowed | **blocked by variable validation** |
| DB changes | applied immediately | wait for the maintenance window |

Variable validations *refuse to plan* production without Multi-AZ, deletion protection,
14 or more days of PITR, or with ECS Exec on.

---

## Security

- **Network:** three subnet tiers. Tasks run in private app subnets with no public IPs and
  **no internet egress at all** (no NAT): AWS APIs are reached via VPC endpoints. RDS sits
  in data subnets that have no route outside the VPC. Security groups are chained by
  reference: internet → ALB :443 → tasks on their port only → RDS :3306 from orders-api
  only. The default security group is stripped of rules. VPC flow logs go to CloudWatch.
- **TLS:** ACM certificate, TLS 1.3/1.2-only policy, HTTP→HTTPS redirect, invalid headers
  dropped. MySQL has `require_secure_transport=ON`, and the app verifies the RDS
  certificate (`VERIFY_IDENTITY` with the RDS CA bundle baked into the image).
- **Secrets:** DB passwords (master + app) and the Django key are generated by Terraform
  as *ephemeral* values and written via **write-only arguments**, so they never appear in
  state, plan files or CI logs. They live in Secrets Manager (customer-managed KMS key)
  and **ECS injects them at task start**. Runtime uses `orders_app` (DML+DDL on `orders.*`
  only); master is injected only so startup can `ensure_db_user`. Rotation is a one-line
  version bump (RUNBOOK §5).
- **IAM least privilege:** each service has its own *execution role* (pull from its own
  repo, write its own log group, read only its own secrets via KMS `ViaService`) and an
  *empty task role*: the app code has no AWS permissions. Task-role trust policies
  carry an `aws:SourceAccount` condition. CI uses OIDC (no keys). The production deploy role can
  only be assumed from the GitHub *production* Environment (or Bitbucket equivalent) and is
  limited to its own state key, `orders-production-*` roles/secrets, its tagged KMS key and
  its Route 53 zone, with explicit denies on IAM users, keys and policies.
- **Containers:** multi-stage builds. orders-api runs as uid 10001 on `python:3.12-slim`
  with only the MySQL client library (the compiler and headers stay in the builder stage).
  notify-svc runs on `node:22-bookworm-slim` as the image `node` user with an apt upgrade
  so OS CRITICAL fixes (e.g. OpenSSL) can land without waiting on a distroless rebuild.
  The build script prints each image's size. In ECS: read-only root filesystem (writable
  `/tmp` volume only), all Linux capabilities dropped, `init` process. CI gates: hadolint,
  Trivy (fails on fixable CRITICAL CVEs), checkov on Terraform and Dockerfiles, `npm audit`,
  ECR scan-on-push.
- **Encryption at rest:** one KMS key per environment (rotation on) for RDS, secrets, every
  log group and the SNS topic.
- **checkov:** all 406 Terraform and 153 Dockerfile checks pass. Each waived check is
  annotated inline next to its resource with the reason (e.g. ALB log buckets can't use
  SSE-KMS). The remaining security-related items are listed under *What I'd add*.

## Reliability and monitoring

- **Logs:** each service logs JSON to `/ecs/orders-<env>/<service>` (`awslogs`,
  non-blocking mode so log back-pressure never stalls the app). notify-svc writes exactly
  one line per request; gunicorn writes structured access logs carrying the ALB trace ID.
  RDS error and slow-query logs and VPC flow logs are exported too.
- **Alarms → SNS** (e-mail subscription in production):

  | Alarm | Condition |
  |---|---|
  | `<svc>-5xx-rate` | target 5xx above 5% of requests for 2 of 3 minutes (ignored below 10 req/min); **also triggers automatic deployment rollback** |
  | `<svc>-cpu-high` | average CPU above 80% for 15 min |
  | `<svc>-unhealthy-targets` | any target unhealthy for 3 min |
  | `<svc>-no-healthy-targets` | zero healthy targets for 2 min (path is down) |
  | `alb-5xx` | more than 10 ALB-generated 502/503/504 in 5 min |
  | `rds-cpu-high`, `rds-free-storage-low` | CPU above 80% for 15 min; less than 2 GiB free |

  Plus a CloudWatch dashboard (requests, 5xx, p95 latency, CPU, RDS, alarm states).
- **Availability:** production runs at least 2 tasks per service across 2 AZs with AZ
  rebalancing, a Multi-AZ database, CPU target-tracking autoscaling, 30 s connection
  draining before a task is stopped, graceful SIGTERM handling in both apps, and a Node
  keep-alive timeout longer than the ALB's (avoids sporadic 502s).
- **Health checks:** `/health` is a liveness check that does **not** touch MySQL, so a DB
  blip doesn't make the ALB drain every task at once (turning degradation into an outage).
  DB reachability is checked by `/orders/health/db` (smoke tests) and the RDS alarms.
- **Migrations:** run at container start under a MySQL `GET_LOCK`, so N tasks starting
  together never race. CI fails if a model change ships without a migration.

### Backups

RDS automated backups give **point-in-time recovery to any second** within the retention
window (transaction logs are shipped about every 5 minutes, so RPO ≤ 5 min).

- **Production: 35 days, the maximum.** The failure that backups really protect against
  here is not hardware (Multi-AZ covers that) but **logical corruption**: a bad migration
  or a bug silently writing wrong order data. That kind of error is often found late, at
  month-end reconciliation, invoicing or a customer complaint. 35 days covers a full
  monthly cycle plus a few days to notice. The cost is negligible: backup storage up to
  the size of the provisioned storage is free, and beyond that it's about $0.10/GB-month
  for incremental changes, so a few dollars a month at this size. Automated backups are
  kept even if the instance is deleted, and a final snapshot is taken.
- **Staging: 3 days.** The data is synthetic and reproducible. 3 days covers a weekend
  and is enough to rehearse the restore drill.
- Automated backups are not an archive and stay in one region. For compliance retention
  and regional disaster recovery, add AWS Backup monthly snapshots kept for 1 year and
  copied to a second region (listed below).

Procedure: [RUNBOOK.md §3](RUNBOOK.md#3-point-in-time-database-restore). It restores to a
new instance, verifies via a one-off task, then either copies back rows or swaps
identifiers.

---

## Trade-offs and decisions

| Decision | Why | Cost of it |
|---|---|---|
| **ECS Fargate** over EKS | Two small services: no control plane fee ($73/mo per EKS cluster), no node patching, native ALB/secrets/IAM integration | Less portable; no Kubernetes ecosystem |
| **Terraform-driven deploys** (`image_tag` variable) rather than CI calling `aws ecs update-service` | One source of truth, no drift, the plan shows exactly what changes, rollback = deploy an old tag | Deploy role needs broad-ish rights; a deploy takes ~1 min longer |
| **Same tag for both services** | Simple promotion and rollback of a known-good pair | Both images rebuild on every commit (cheap here; per-service tags if the repo grows) |
| **VPC endpoints instead of NAT** | No internet egress from tasks at all; cost comparable to NAT | Any future outbound internet call needs a NAT (`nat_gateway_count`) |
| **Migrations in the entrypoint** under an advisory lock | No extra orchestration; safe with concurrent tasks | Long migrations delay startup (grace period 60s). At scale, move them to a dedicated pre-deploy task |
| **App user `orders_app` (not master) for runtime + migrations** | Least privilege on `orders.*`; same entrypoint migrate path; master only for `ensure_db_user` | Master password still in the task env for bootstrap; a later harden drops it from the service task def |
| **`/health` doesn't check the DB** | Prevents a DB blip from draining all targets | A task with broken DB config still looks healthy to the ALB (caught by smoke tests and the 5xx alarm) |
| **Secrets rotated by version bump**, not Secrets Manager auto-rotation | Write-only flow keeps secrets out of state; simple and auditable | Manual; auto-rotation needs a Lambda plus app reconnect logic |
| **Plan saved before approval, applied after** | The approver approves exactly what runs | A stale plan (prod changed meanwhile) means re-running the pipeline |
| **GitHub "Re-run jobs" / Bitbucket "Redeploy"** not used for rollback | It would re-apply an old, stale production plan | Rollback is a dedicated workflow / custom pipeline instead (one click + optional tag) |
| **Staging endpoints in 1 AZ, single-AZ DB** | Halves those costs | Staging is less resilient than production (acceptable) |

## What I'd add for production

1. **AWS WAF** on the ALB (AWS managed common/bad-inputs rule groups, IP rate limiting).
2. **Tighter DB credentials:** drop `DB_ADMIN_*` from the long-running task definition
   (bootstrap via one-off only); optional migrator user (DDL-only) vs DML-only runtime;
   or **IAM database authentication** (needs token refresh in the app).
3. **AWS Backup:** monthly snapshots kept 1 year, **cross-region copy**, vault lock.
   Quarterly restore drills with the RTO recorded.
4. **Tracing and APM:** OpenTelemetry → X-Ray/ADOT sidecar. RDS Performance (Database)
   Insights and Enhanced Monitoring.
5. **Blue/green or canary** deploys (ECS native blue/green with a bake time and alarm
   checks) instead of a plain rolling update; separate pre-deploy migration task.
6. **SLOs and paging:** availability/latency SLOs with burn-rate alarms; SNS → PagerDuty
   or Opsgenie; ALB `TargetResponseTime` p99 alarm; synthetic canaries (CloudWatch
   Synthetics) from outside AWS.
7. **Supply chain:** image signing (cosign or AWS Signer) verified before deploy, SBOMs,
   base images pinned by digest with Renovate/Dependabot updates, ECR enhanced scanning
   (Inspector).
8. **Accounts and guard rails:** AWS Organizations with separate staging, production and
   tooling accounts, SCPs, CloudTrail organisation trail, GuardDuty, Security Hub, AWS
   Config. A permission boundary on roles the deploy role creates.
9. **Secrets:** automatic rotation (Lambda) with the app re-reading credentials on auth
   failure.
10. **Cost:** a Compute Savings Plan, an RDS reserved instance, Graviton/ARM64 images (about
    20% cheaper Fargate), Fargate Spot plus scale-to-zero outside office hours for
    staging, and AWS Budgets alerts.
11. **Policy as code** in CI: OPA/conftest on the plan JSON, Infracost comment on PRs, and
    the plan posted as a PR comment.

---

## Estimated monthly AWS cost (eu-west-2, on-demand, low traffic)

Prices are London list prices: Fargate $0.04656 per vCPU-hour and $0.00511 per GB-hour;
RDS MySQL db.t4g.micro ≈ $13/mo, db.t4g.small ≈ $26/mo; ALB ≈ $0.027/h; interface
endpoint ≈ $0.011 per AZ-hour. 730 h/month. Excludes data transfer beyond a few GB,
tax, and Route 53 zones you already own.

| Item | Staging | Production |
|---|---:|---:|
| Fargate tasks (min counts) | 2 × 0.25 vCPU/0.5 GB = **$21** | 2 × 0.5/1 GB + 2 × 0.25/0.5 GB = **$62** |
| Application Load Balancer (+ LCUs) | $21 | $23 |
| RDS MySQL + gp3 20 GB (+ backup storage) | Single-AZ micro: $16 | Multi-AZ small: $59 |
| Interface VPC endpoints (ECR×2, Logs, Secrets, +SSM in stg) | 5 × 1 AZ: $40 | 4 × 2 AZ: $64 |
| CloudWatch (logs, alarms, Container Insights, dashboard) | $8 | $15 |
| KMS, Secrets Manager, ECR, S3, misc. | $5 | $5 |
| **Total** | **≈ $110 / month** | **≈ $230 / month** |

**≈ $340/month for both environments.** Autoscaling to the production maximums adds up to
about $120. Biggest levers: an RDS reserved instance and a Savings Plan (−25 to 30% on those
lines), ARM64 Fargate (−20%), scaling staging to zero out of hours (about −$20), and putting
staging's endpoints behind one shared NAT instead.

---

## Testing what's in this repo

| Check | Command | Runs in CI |
|---|---|---|
| Django tests (12), coverage ≥ 80% | `make test-orders` (CI: against MySQL 8.4) | ✓ |
| notify-svc tests (5) + ESLint | `make test-notify` | ✓ |
| Deploy/rollback script tests (9) | `make test-scripts` | ✓ |
| ruff, ESLint, shellcheck | `make lint` | ✓ |
| terraform fmt + validate | `make validate` | ✓ |
| checkov (Terraform + Dockerfiles) | `make scan` | ✓ |
| hadolint, image build, Trivy | `scripts/ci/build-images.sh <tag>` | ✓ |
| Local end-to-end | `make up && make smoke-local` | |
