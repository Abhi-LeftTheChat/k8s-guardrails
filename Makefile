SHELL := /bin/bash
.DEFAULT_GOAL := help
PYTHON ?= $(if $(wildcard .venv/bin/python),.venv/bin/python,python3)
export RUN JOB LOAD_SECONDS
.PHONY: help check up down metrics web images ci-test policy-test kyverno-install kyverno-apply admission-test experiment summary report all test-all

help: ## List project commands
	@awk 'BEGIN {FS = ":.*## "} /^[a-z-]+:.*## / {printf "  %-17s %s\n", $$1, $$2}' $(MAKEFILE_LIST)
check: ## Check local tools and Docker resources
	bash scripts/check-tools.sh
up: ## Provision the kind cluster and metrics-server
	bash cluster/setup.sh
down: ## Delete the local kind cluster and its stored reports
	bash cluster/teardown.sh
metrics: ## Install and wait for metrics-server
	bash cluster/metrics-server.sh
web: ## Deploy the web service and wait for rollout
	bash scripts/web.sh
images: ## Build and load the stress and audit images
	bash scripts/images.sh
ci-test: ## Check the good and bad manifest fixtures
	bash tests/ci-tests.sh
policy-test: ## Test Rego and check deployment manifests
	conftest verify --policy policy
	conftest test k8s/ --policy policy
kyverno-install: ## Install the pinned Kyverno Helm chart
	bash kyverno/install.sh
kyverno-apply: ## Apply batch defaults and enforce validation
	bash kyverno/apply.sh
admission-test: ## Run T3 through T6 against the cluster
	bash tests/admission-tests.sh
experiment: ## Measure latency with RUN=name and optional JOB=manifest
	@bash experiments/run.sh "$$RUN" "$$JOB"
summary: ## Generate the experiment table and chart from measured runs
	$(PYTHON) -m experiments.summarise
report: ## Run the audit CronJob once and show its report
	bash audit/run.sh
all: ## Build and deploy the complete local project
	bash scripts/bootstrap.sh
test-all: ## Run the full local and GitHub verification suite
	PYTHON="$(PYTHON)" bash tests/run-all.sh
