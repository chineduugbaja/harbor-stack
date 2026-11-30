# Developer shortcuts. CI runs the same commands (see .github/workflows/ci.yml).
SHELL := /bin/bash
ENV ?= staging

.PHONY: help up down logs smoke-local test test-orders test-notify test-scripts lint fmt validate scan plan deploy rollback history

help: ## list targets
	@grep -E '^[a-zA-Z_-]+:.*?## ' $(MAKEFILE_LIST) | awk 'BEGIN{FS=":.*?## "}{printf "  %-14s %s\n", $$1, $$2}'

# ---------------------------------------------------------------- local
up: ## build and start both services + MySQL (http://localhost:8080)
	docker compose up --build -d
	@echo "orders: curl localhost:8080/orders   notify: curl localhost:8080/notify"

down: ## stop and remove the local stack (keeps the MySQL volume)
	docker compose down

logs: ## follow logs from the local stack
	docker compose logs -f orders-api notify-svc

smoke-local: ## hit the local stack through the nginx edge
	curl -fsS localhost:8080/orders && echo
	curl -fsS localhost:8080/orders/health/db && echo
	curl -fsS localhost:8080/notify && echo

# ---------------------------------------------------------------- checks
test: test-orders test-notify test-scripts ## all unit tests

test-orders: ## Django tests (SQLite; CI runs them against MySQL 8.4)
	cd apps/orders-api && DB_ENGINE=sqlite DJANGO_TESTING=1 python manage.py test

test-notify: ## node:test suite
	cd apps/notify-svc && npm test

test-scripts: ## deploy/rollback scripts against fake aws/terraform
	bash scripts/tests/test_scripts.sh

lint: ## ruff, eslint, shellcheck
	cd apps/orders-api && ruff check . && ruff format --check .
	cd apps/notify-svc && npm run lint
	shellcheck scripts/*.sh scripts/ci/*.sh scripts/tests/*.sh apps/orders-api/docker-entrypoint.sh

fmt: ## format Terraform and Python
	terraform fmt -recursive infra
	cd apps/orders-api && ruff format .

validate: ## terraform validate (no backend)
	for d in infra/bootstrap infra/live; do terraform -chdir=$$d init -backend=false -input=false >/dev/null && terraform -chdir=$$d validate; done

scan: ## checkov on Terraform and Dockerfiles
	checkov -d infra --framework terraform --compact --quiet
	checkov --framework dockerfile -f apps/orders-api/Dockerfile -f apps/notify-svc/Dockerfile --compact --quiet

# ---------------------------------------------------------------- AWS (needs credentials)
plan: ## terraform plan for ENV with the currently deployed image
	scripts/tf-plan.sh $(ENV)

deploy: ## deploy TAG to ENV:  make deploy ENV=staging TAG=<git sha>
	@test -n "$(TAG)" || (echo "TAG=<git sha> required" && exit 1)
	scripts/deploy.sh $(ENV) $(TAG)

rollback: ## roll ENV back (to TAG if given, else the previous release)
	scripts/rollback.sh $(ENV) $(TAG)

history: ## release history of ENV
	scripts/rollback.sh $(ENV) --list
