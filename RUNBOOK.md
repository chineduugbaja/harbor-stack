# Runbook: orders-platform

On-call procedures for `orders-api` and `notify-svc` on ECS Fargate (staging and production).
Commands assume `AWS_REGION=eu-west-2`. Run them with credentials for the target account,
either locally or by running the GitHub **Rollback** workflow (or Bitbucket custom pipeline).

| What | Where |
|---|---|
| Dashboard | `terraform -chdir=infra/live output dashboard_url`, or CloudWatch → Dashboards → `orders-<env>` |
| Alarms | CloudWatch → Alarms, prefix `orders-<env>-`. Notifications go to SNS topic `orders-<env>-alarms` |
| App logs | `aws logs tail /ecs/orders-<env>/orders-api --follow` (same for `notify-svc`) |
| ECS events | `aws ecs describe-services --cluster orders-<env> --services orders-api --query 'services[0].events[:10]'` |
| Release history | `scripts/rollback.sh <env> --list` |

---

## 1. Alarm quick reference

| Alarm | Usually means | First moves |
|---|---|---|
| `*-orders-api-5xx-rate` / `*-notify-svc-5xx-rate` | More than 5% of requests fail (once traffic is at least 10 req/min) | If a deploy is in progress, ECS rolls it back on this alarm by itself; confirm with ECS events. Otherwise check logs (Logs Insights query below) and DB health. If a recent release is the cause, follow [§2](#2-rolling-back-a-bad-release). |
| `*-unhealthy-targets` | At least one task is failing `/health` | ECS events: OOM (exit 137)? Image pull failure? Health check timeouts under CPU pressure? |
| `*-no-healthy-targets` | **That path is down** | Page. Check ECS events and stopped-task reasons: `aws ecs list-tasks --cluster orders-<env> --desired-status STOPPED`, then `describe-tasks` → `stoppedReason`. |
| `*-cpu-high` | Average CPU above 80% for 15 min | Autoscaling may be at `max_count`. Raise it in tfvars, or look for a hot loop or slow query. |
| `*-alb-5xx` | 502/503/504 produced by the ALB itself | 503 means no healthy targets. 502 means tasks are resetting connections (crash, OOM). 504 means app timeouts (DB slow?). |
| `*-rds-cpu-high`, `*-rds-free-storage-low` | DB under pressure or storage near its autoscaling ceiling | Performance and slow-query logs: `/aws/rds/instance/orders-<env>/slowquery` |

Logs Insights, recent 5xx with context (log group `/ecs/orders-<env>/orders-api`):

```
fields @timestamp, method, path, status, duration_ms, request_id
| filter logger = "access" and status >= 500
| sort @timestamp desc
| limit 50
```

---

## 2. Rolling back a bad release

### 2.0 Automatic rollback (already in place)

Every ECS service has two automatic safety nets. Both return the service to the last
working task definition without anyone acting:

1. **Deployment circuit breaker**: new tasks that never become healthy (crash loop,
   failing `/health`, failed image pull).
2. **CloudWatch alarm rollback**: new tasks that are healthy but serve 5xx
   (`<service>-5xx-rate` is attached to the deployment).

After an automatic rollback, `scripts/verify-release.sh` fails the pipeline step with
*"ECS rolled the deployment back"*. Nothing more is needed to restore service. The
remaining steps are to **stop the bad commit from being redeployed** and investigate:

```bash
git revert <bad-sha> && git push   # via a PR; main must not keep the bad change
```

> ⚠️ After any rollback, `main` still contains the bad commit. The next merge
> deploys main's HEAD, so revert or fix forward **before** merging anything else.

### 2.1 Standard rollback: GitHub Actions workflow (recommended)

Use this when a release passed verification but turned out to be bad, for example a
functional bug or a slow memory leak.

1. GitHub → **Actions → Rollback → Run workflow**.
2. Inputs:
   - `environment`: `staging` or `production`.
   - `image_tag`: leave **empty** to roll back to the release before the one that
     is running, or give a specific git SHA (see the `--list` output in the job log).
   - `mode`: `terraform` (default) or `fast`.
3. Run. Production needs a reviewer on the *production* Environment. The IAM deploy
   role can only be assumed from that Environment (`repo:…:environment:production`).

(Bitbucket equivalent: **Pipelines → Run pipeline** → `rollback-production` /
`rollback-staging` with `IMAGE_TAG` / `MODE`.)

What it does (`scripts/rollback.sh <env> [tag]`):

1. Prints the release history and works out the target tag (the newest release whose tag
   differs from what is running).
2. Checks that both images for that tag still exist in ECR. Lifecycle keeps the last 50.
3. Runs `scripts/deploy.sh <env> <tag>`, the **same path as a normal release**:
   `terraform plan`/`apply` with `image_tag=<tag>`, a wait for ECS steady state,
   `verify-release.sh`, and smoke tests through the ALB.

Because the rollback goes through Terraform, state keeps describing what is running and
nothing needs reconciling afterwards. It takes about 3 to 6 minutes. Only the
**application image** is rolled back: infrastructure stays at `main`'s Terraform config.

From a workstation, with the deploy role's credentials:

```bash
scripts/rollback.sh production --list          # history: revision -> tag
scripts/rollback.sh production                 # previous release
scripts/rollback.sh production 3f9c2ab...      # a specific release
```

### 2.2 Break-glass rollback: `--fast` (Terraform unavailable)

Use this only when Terraform cannot run, for example a stuck state lock, a CI
outage, or a provider bug blocking `apply`:

```bash
scripts/rollback.sh production --fast            # or: <tag> --fast
# or the Rollback workflow / custom pipeline with mode=fast
```

This points each ECS service straight at its existing task-definition revision for the
target tag (`aws ecs update-service`) and waits for `services-stable`. It takes about
2 to 3 minutes.

Afterwards Terraform state still references the bad tag. Reconcile it as soon as
Terraform works again by running the standard rollback with the same tag, or by merging
the revert. Don't leave the environment drifted.

### 2.3 Database migrations and rollback

An image rollback never rolls back the schema. That stays safe only if migrations are
**backward compatible with the previous release** (expand/contract):

- ✅ add a nullable column or a new table, backfill, and only use it in the *next* release
- ✅ drop or rename a column in a release **after** the code that reads it is gone
- ❌ rename, drop or retype a column in the same release as the code change

`makemigrations --check` in CI catches model changes that ship without a migration.
Review should check the expand/contract rule. If a release ran a destructive migration
and data was lost, rolling back the image is not enough: go to [§3](#3-point-in-time-database-restore).

---

## 3. Point-in-time database restore

**When:** data was corrupted or deleted (bad migration, buggy code, manual mistake).
**Not for:** instance or AZ failure. Production is Multi-AZ, and RDS fails over
automatically in about 1 to 2 minutes.

**Window:** production keeps 35 days and staging 3 days, restorable to any second up
to `LatestRestorableTime` (normally less than 5 minutes ago).
**Typical RTO:** 20 to 40 minutes for this database size. Measure it in the staging drill.

The rule: **always restore to a new instance**, verify it, then either copy back the
affected rows or cut over. Never overwrite the only copy of the evidence.

### 3.1 Decide the restore time

Find the last good moment (UTC) from the app logs, the deploy time of the bad release
(Bitbucket deployment history), or the migration log line `Applying orders.00xx...`.
Then check it falls inside the window:

```bash
ENV=production
DB=orders-$ENV
aws rds describe-db-instances --db-instance-identifier $DB \
  --query 'DBInstances[0].{latest:LatestRestorableTime,retentionDays:BackupRetentionPeriod}'
aws rds describe-db-instance-automated-backups --db-instance-identifier $DB \
  --query 'DBInstanceAutomatedBackups[0].RestoreWindow'
```

### 3.2 (Optional) Stop further damage

If bad writes are still happening, roll back the release first ([§2](#2-rolling-back-a-bad-release)).
If you are going to cut over (§3.5 option B), you can stop the API to freeze writes.
Autoscaling owns the desired count, so set its minimum to 0 first:

```bash
aws application-autoscaling register-scalable-target --service-namespace ecs \
  --resource-id service/orders-$ENV/orders-api --scalable-dimension ecs:service:DesiredCount \
  --min-capacity 0 --max-capacity 0
aws ecs update-service --cluster orders-$ENV --service orders-api --desired-count 0
```

### 3.3 Restore to a new instance

The restored instance uses the same private subnets, security group (so orders-api tasks
can reach it), parameter group (TLS enforced) and KMS key:

```bash
RESTORE_TIME=2026-11-25T13:58:00Z                 # last good moment, UTC
NEW=$DB-pitr-$(date -u +%Y%m%d%H%M)
DB_SG=$(aws rds describe-db-instances --db-instance-identifier $DB \
  --query 'DBInstances[0].VpcSecurityGroups[0].VpcSecurityGroupId' --output text)

aws rds restore-db-instance-to-point-in-time \
  --source-db-instance-identifier $DB \
  --target-db-instance-identifier $NEW \
  --restore-time $RESTORE_TIME \
  --db-subnet-group-name $DB \
  --vpc-security-group-ids $DB_SG \
  --db-parameter-group-name $DB-mysql84 \
  --db-instance-class db.t4g.small \
  --storage-type gp3 \
  --no-publicly-accessible \
  --copy-tags-to-snapshot \
  --deletion-protection \
  --enable-cloudwatch-logs-exports error slowquery

aws rds wait db-instance-available --db-instance-identifier $NEW
NEW_HOST=$(aws rds describe-db-instances --db-instance-identifier $NEW \
  --query 'DBInstances[0].Endpoint.Address' --output text)
```

Set `--db-instance-class` to match the source (`db.t4g.micro` in staging). The restored
instance keeps the master password from the restore point. That is the same
as the current secret unless the password was rotated since then; if it was, see §5.

### 3.4 Verify the restored data

There is no bastion host. Instead, run a one-off container from the current orders-api
task definition (same network, same secrets) pointed at the restored host:

```bash
scripts/run-oneoff.sh $ENV --db-host $NEW_HOST -- \
  python manage.py shell -c "from orders.models import Order; print(Order.objects.count(), Order.objects.order_by('-created_at').first())"
```

Compare with the live DB (the same command without `--db-host`). Check that the rows you
expect to recover are present.

### 3.5 Recover

**Option A: surgical (preferred when only some rows are wrong).** Write a small,
reviewed management command that reads the correct rows from the restored DB and upserts
them into the live DB. Add a second `DATABASES` alias whose host comes from a
`RESTORE_DB_HOST` env var, and pass that variable as an override. Run it with
`scripts/run-oneoff.sh`. The live instance, its Terraform state and its endpoint stay
untouched.

**Option B: full cutover (when most of the data is bad).** Swap instance identifiers so
the restored DB takes over the original endpoint hostname. The app config doesn't change.

```bash
STAMP=$(date -u +%Y%m%d%H%M)
aws rds modify-db-instance --db-instance-identifier $DB --new-db-instance-identifier $DB-corrupt-$STAMP --apply-immediately
aws rds wait db-instance-available --db-instance-identifier $DB-corrupt-$STAMP
aws rds modify-db-instance --db-instance-identifier $NEW --new-db-instance-identifier $DB --apply-immediately
aws rds wait db-instance-available --db-instance-identifier $DB
aws rds modify-db-instance --db-instance-identifier $DB --multi-az --apply-immediately   # restore is Single-AZ by default

# Re-point Terraform state at the new instance (state tracks the old one by resource id).
terraform -chdir=infra/live init -backend-config=../environments/$ENV.backend.hcl
terraform -chdir=infra/live state rm module.database.aws_db_instance.this
CURRENT_TAG=$(aws ecs describe-task-definition --query 'taskDefinition.containerDefinitions[0].image' --output text \
  --task-definition "$(aws ecs describe-services --cluster orders-$ENV --services orders-api --query 'services[0].taskDefinition' --output text)" | sed 's/.*://')
terraform -chdir=infra/live import -var-file=../environments/$ENV.tfvars -var image_tag=$CURRENT_TAG \
  module.database.aws_db_instance.this $DB
scripts/tf-plan.sh $ENV $CURRENT_TAG   # expect no changes (or only cosmetic ones); review before any apply

# Drop pooled connections that still point at the old instance's IP.
aws ecs update-service --cluster orders-$ENV --service orders-api --force-new-deployment
```

If you scaled the API to 0 in §3.2, restore the autoscaling bounds by re-running the
normal deploy (`scripts/deploy.sh $ENV <current tag>`), which re-applies `min/max_count`.

### 3.6 Afterwards

- Smoke test: `scripts/smoke-test.sh https://api.example.com`.
- Keep the `-corrupt-` (or `-pitr-`) instance for 7 days for forensics, then delete it:
  disable deletion protection and take a final snapshot.
- Write the incident review. Record the actual RTO and RPO.

### 3.7 Drill

Run §3.1 to §3.4 against **staging** every quarter. A backup that has never been restored
is a hope, not a backup.

---

## 4. Other procedures

### Deploy a specific version (roll forward)

Run the custom pipeline `rollback-<env>` with `IMAGE_TAG=<sha>`. Any tag still in ECR can
be deployed. Locally: `scripts/deploy.sh <env> <sha>`.

### Debug shell (staging only)

```bash
TASK=$(aws ecs list-tasks --cluster orders-staging --service-name orders-api --query 'taskArns[0]' --output text)
aws ecs execute-command --cluster orders-staging --task $TASK --container orders-api --interactive --command "/bin/sh"
```

ECS Exec is disabled in production (enforced by a Terraform variable validation). Use
`scripts/run-oneoff.sh` there.

---

## 5. Rotate DB passwords / Django secret key

Runtime uses `orders_app` (`…/db/app`). Master (`…/db/master`) is for bootstrap
(`ensure_db_user`) and break-glass only.

1. In a PR, increment one of these in `infra/environments/<env>.tfvars`:
   - `db_app_password_version` — rotates the app user (preferred for routine rotation)
   - `db_password_version` — rotates the RDS master password
   - `django_secret_key_version` — rotates Django's `SECRET_KEY`
2. Merge. The apply generates a new random value and writes it to RDS (master only) and/or
   Secrets Manager through write-only arguments, so it never appears in state or plan files.
   The version is passed into the task definition, so ECS rolls orders-api onto the new
   secret. On start, `ensure_db_user` reapplies `ALTER USER` / `GRANT` for `orders_app`.
3. Expect a short window (under 1 minute) where old tasks can't open *new* DB
   connections. Rotate during low traffic.
