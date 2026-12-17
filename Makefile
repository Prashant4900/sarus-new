.PHONY: help bootstrap format format-check analyze test check serve cli activate-cli clean agy

.DEFAULT_GOAL := help

help: ## Show available shortcut commands
	@grep -E '^[a-zA-Z_-]+:.*?## .*$$' $(MAKEFILE_LIST) | awk 'BEGIN {FS = ":.*?## "}; {printf "  \033[36m%-14s\033[0m %s\n", $$1, $$2}'

bootstrap: ## Bootstrap the Melos workspace
	dart run melos bootstrap

format: ## Format all Dart files in the workspace
	dart run melos format

format-check: ## Verify Dart formatting without modifying files
	dart run melos format --set-exit-if-changed

analyze: ## Run static analysis across all packages
	dart run melos analyze

test: ## Run tests across all packages
	dart run melos test

check: format-check analyze test ## Run format check, analyzer, and tests

serve: ## Start the example server (use PORT=3000 make serve to override)
	cd example && dart run bin/server.dart

cli: ## Run the sarus CLI from the workspace
	dart run sarus_cli:sarus $(ARGS)

activate-cli: ## Globally activate sarus_cli so `sarus` is available on PATH
	dart pub global activate --source path packages/sarus_cli

clean: ## Clean workspace build and tooling artifacts
	dart run melos clean

agy:
	agy --conversation=1e398bc5-eb28-419f-8807-3e401a19933e