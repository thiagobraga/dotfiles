# dotfiles test suite. Full documentation: tests/README.md
SHELL := bash
.DEFAULT_GOAL := help

DOCKER  ?= docker
COMPOSE := $(DOCKER) compose -f tests/docker-compose.yml
RUN     := $(COMPOSE) run --rm -T
IMAGE_STAMP := tests/.images.stamp
IMAGE_INPUTS := tests/containers/tester/Dockerfile tests/containers/pwsh/Dockerfile tests/docker-compose.yml

.PHONY: help images test test-fast render lint unit test-linux test-linux-full \
        test-windows-fast test-windows-lint test-windows-unit \
        windows-vm-up windows-vm-up-win10 windows-vm-stop windows-vm-status windows-vm-destroy clean

help: ## Show available targets
	@awk 'BEGIN {FS = ":.*##"} /^[a-zA-Z_-]+:.*##/ {printf "  \033[36m%-22s\033[0m %s\n", $$1, $$2}' $(MAKEFILE_LIST)

$(IMAGE_STAMP): $(IMAGE_INPUTS)
	$(COMPOSE) build
	@touch $@

images: $(IMAGE_STAMP) ## Build the test container images

test: render lint unit test-linux test-windows-fast ## Default suite (Docker only, no network beyond image build)

test-fast: render lint unit ## Static checks: render matrix + shellcheck + bats

render: $(IMAGE_STAMP) ## Render every template across the OS/desktop/full matrix
	$(RUN) tester bash /mnt/dotfiles-ro/tests/render/run.sh

lint: $(IMAGE_STAMP) ## shellcheck all shell content (severity=warning)
	$(RUN) tester bash /mnt/dotfiles-ro/tests/lint/run.sh

unit: $(IMAGE_STAMP) ## bats unit tests for .helpers/utils.sh
	$(RUN) tester bats /mnt/dotfiles-ro/tests/unit

test-linux: $(IMAGE_STAMP) ## Mocked integration: init/plan/apply/idempotency per environment
	@for mode in server-minimal server-full server-full-disabled desktop-minimal desktop-full; do \
	  echo "### integration: $$mode"; \
	  $(RUN) tester bash /mnt/dotfiles-ro/tests/integration/run.sh $$mode || exit 1; \
	done

test-linux-full: $(IMAGE_STAMP) ## REAL apt + network bootstrap on clean Ubuntu (opt-in, slow)
	$(COMPOSE) run --rm -T --user root -e HOME=/root tester bash /mnt/dotfiles-ro/tests/integration/full.sh

test-windows-fast: test-windows-lint test-windows-unit ## PSScriptAnalyzer + Pester in a container

test-windows-lint: $(IMAGE_STAMP) ## PSScriptAnalyzer (errors fail, warnings reported)
	$(RUN) pwsh pwsh -NoProfile -File /mnt/dotfiles-ro/tests/windows/lint.ps1

test-windows-unit: $(IMAGE_STAMP) ## Pester unit tests for the winget script
	$(RUN) pwsh pwsh -NoProfile -File /mnt/dotfiles-ro/tests/windows/run-pester.ps1

windows-vm-up: ## Start the Windows 11 VM (local only; first run downloads Windows)
	bash tests/windows/vm.sh start win11

windows-vm-up-win10: ## Start the Windows 10 VM
	bash tests/windows/vm.sh start win10

windows-vm-stop: ## Stop the VM(s), keeping the installed disk
	bash tests/windows/vm.sh stop

windows-vm-status: ## Show VM containers
	bash tests/windows/vm.sh status

windows-vm-destroy: ## Delete the Windows 11 VM and its disk (full reinstall next time)
	bash tests/windows/vm.sh destroy win11

clean: ## Remove test containers and locally built test images
	$(COMPOSE) down --rmi local --remove-orphans || true
	rm -f $(IMAGE_STAMP)
