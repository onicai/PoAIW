SHELL := /bin/bash

# Disable built-in rules and variables
MAKEFLAGS += --no-builtin-rules
MAKEFLAGS += --no-builtin-variables

CANISTER_NAME  = game_state_canister
NETWORKS       = prd testing development demo
VERIFY_NETWORK ?= prd

###########################################################################
# Help
#
.PHONY: help
help:
	@echo "Makefile targets:"
	@echo "  smoketest          - Start dfx, deploy canister, and run smoke tests"
	@echo "  test-payments      - Start an icp-cli network and test the payments (see test_payments/)"
	@echo "  build-wasm         - builds wasm using dfx and prints wasm-hash"
	@echo "  docker-build-base  - builds the Docker base image with dfx, mops"
	@echo "  docker-build-wasm  - builds wasm using Docker (reproducible build)"
	@echo "  docker-verify-wasm - verifies Docker-built wasm matches deployed canister"
	@echo "  help               - Show this help message"

###########################################################################
# Smoke tests
#
.PHONY: smoketest
smoketest:
	dfx stop
	dfx start --clean --background
	$(MAKE) docker-build-wasm
	dfx canister create $(CANISTER_NAME)
	dfx canister install --wasm out/$(CANISTER_NAME).wasm \
		--mode install $(CANISTER_NAME)
	pytest -vv --exitfirst test/test_game_state_canister.py
	dfx stop

PAYMENT_TESTS ?= test_payments.py test_payment_once.py test_payouts.py

# The network gives ICP and cycles only to the identities that exist when it starts
.PHONY: test-payments
test-payments:
	cd test_payments && \
	for name in pay-admin pay-seller pay-buyer pay-stranger; do \
		icp identity principal --identity $$name >/dev/null 2>&1 || icp identity new $$name --storage plaintext >/dev/null; \
	done && \
	trap 'icp network stop' EXIT && \
	icp network start -d && \
	pytest -vv $(PAYMENT_TESTS)

###########################################################################
# Local builds
#
.PHONY: build-wasm
build-wasm:
	dfx build $(CANISTER_NAME) --network ic
	@echo "Wasm hash (SHA256):"
	@shasum -a 256 .dfx/ic/canisters/$(CANISTER_NAME)/$(CANISTER_NAME).wasm | cut -d ' ' -f 1

###########################################################################
# Docker-based reproducible builds
#
.PHONY: docker-build-base
docker-build-base:
	cd docker && docker compose build base

.PHONY: docker-build-wasm
docker-build-wasm:
	cd docker && docker compose build --no-cache wasm && docker compose run --rm wasm
	@echo "Wasm hash (Docker build):"
	@shasum -a 256 out/$(CANISTER_NAME).wasm | cut -d ' ' -f 1
	@for net in $(NETWORKS); do \
		mkdir -p .dfx/$$net/canisters/$(CANISTER_NAME); \
		cp -r out/* .dfx/$$net/canisters/$(CANISTER_NAME)/; \
	done
	@echo "Copied dfx build artifacts to .dfx/{$(NETWORKS)}/canisters/$(CANISTER_NAME)/"

.PHONY: docker-verify-wasm
docker-verify-wasm:
	@echo "Building wasm with Docker..."
	@cd docker && docker compose build --no-cache wasm && docker compose run --rm wasm
	@LOCAL_HASH=$$(shasum -a 256 out/$(CANISTER_NAME).wasm | cut -d ' ' -f 1); \
	echo "Docker wasm hash:   $$LOCAL_HASH"; \
	DEPLOYED_HASH=$$(dfx canister info $(CANISTER_NAME) --network $(VERIFY_NETWORK) | grep "Module hash:" | sed 's/Module hash: 0x//'); \
	echo "Deployed wasm hash ($(VERIFY_NETWORK)): $$DEPLOYED_HASH"; \
	if [ "$$LOCAL_HASH" = "$$DEPLOYED_HASH" ]; then \
		echo "✅ MATCH: Docker build matches deployed canister $(CANISTER_NAME) on $(VERIFY_NETWORK)"; \
	else \
		echo "❌ MISMATCH: Docker build does NOT match deployed canister $(CANISTER_NAME) on $(VERIFY_NETWORK)"; \
		exit 1; \
	fi
