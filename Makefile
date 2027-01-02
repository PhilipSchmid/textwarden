# Makefile for TextWarden Grammar Checker
# macOS-native grammar checker with Rust + Swift

.PHONY: help build build-rust build-swift \
        run run-only install uninstall \
        test test-rust test-swift test-desktop test-e2e-tools test-browser clean clean-all clean-derived \
        ci-check fmt fmt-rust fmt-swift lint lint-rust lint-swift \
        logs kill status reset reset-onboarding xcode version \
        release release-alpha release-beta release-rc release-upload \
        help-book cpu-benchmark cpu-check grammar-eval grammar-memory harper-memory

# Default target
.DEFAULT_GOAL := help

# Colors for output
RED := \033[0;31m
GREEN := \033[0;32m
YELLOW := \033[1;33m
BLUE := \033[0;34m
NC := \033[0m # No Color

# Project paths
PROJECT := TextWarden.xcodeproj
SCHEME := TextWarden
CONFIGURATION := Release
override DEV_PROCESS := TextWarden Dev
override APP_NAME := $(DEV_PROCESS).app
override APP_ID := io.textwarden.TextWarden.Dev
RUST_DIR := GrammarEngine

##@ Help

help: ## Show this help message
	@echo "$(GREEN)TextWarden - Build Commands$(NC)"
	@echo ""
	@awk 'BEGIN {FS = ":.*##"; printf "$(BLUE)Usage:$(NC) make $(YELLOW)<target>$(NC)\n\n"} /^[a-zA-Z_-]+:.*?##/ { printf "  $(YELLOW)%-15s$(NC) %s\n", $$1, $$2 } /^##@/ { printf "\n$(BLUE)%s$(NC)\n", substr($$0, 5) } ' $(MAKEFILE_LIST)

##@ Building

build: build-rust build-swift ## Build the project

build-rust: ## Build Rust library
	@echo "$(BLUE)🦀 Building Rust grammar engine...$(NC)"
	@CONFIGURATION="$(CONFIGURATION)" ./Scripts/build-rust.sh
	@echo "$(GREEN)✅ Rust build complete$(NC)"

build-swift: ## Build Swift app
	@echo "$(BLUE)🍎 Building Swift app...$(NC)"
	@xcodebuild -quiet -project $(PROJECT) -scheme $(SCHEME) -configuration $(CONFIGURATION) build
	@echo "$(GREEN)✅ Swift build complete$(NC)"

##@ Running

run: build ## Build, install, and run TextWarden Dev
	@$(MAKE) install
	@$(MAKE) run-only

run-only: kill ## Restart the installed Dev app
	@open "/Applications/$(APP_NAME)"
	@echo "$(GREEN)✅ TextWarden Dev launched$(NC)"

kill: ## Stop TextWarden Dev
	@if pgrep -x "$(DEV_PROCESS)" > /dev/null; then \
		killall "$(DEV_PROCESS)" && sleep 1 || exit 1; \
		echo "$(GREEN)✅ Stopped$(NC)"; \
	else \
		echo "$(BLUE)Not running$(NC)"; \
	fi

status: ## Show app status
	@if pgrep -x "$(DEV_PROCESS)" > /dev/null; then \
		echo "$(GREEN)✅ Running$(NC) (PID: $$(pgrep -x "$(DEV_PROCESS)"))"; \
	else \
		echo "$(RED)Not running$(NC)"; \
	fi

logs: ## Watch app logs
	@echo "$(BLUE)Watching logs (Ctrl+C to stop)...$(NC)"
	@log stream --predicate 'subsystem == "$(APP_ID)"' --style compact --color always 2>/dev/null || \
	 log stream --predicate 'subsystem == "$(APP_ID)"' --style compact

##@ Testing

test: test-rust test-swift test-e2e-tools test-browser ## Run the default local tests
	@python3 -B Scripts/check-localizations.py

test-browser: ## Run browser extension checks (requires Node.js)
	@node --check BrowserExtension/content.js
	@node --check BrowserExtension/background.js
	@node --test BrowserExtension/tests/*.test.cjs
	@python3 -m unittest discover -s BrowserExtension/tests -p 'test_*.py'

test-rust: ## Run Rust tests
	@echo "$(BLUE)🦀 Running Rust tests...$(NC)"
	@cd $(RUST_DIR) && cargo test --locked
	@echo "$(GREEN)✅ Rust tests passed$(NC)"

test-swift: ## Run Swift tests (unit tests only, excludes performance benchmarks)
	@echo "$(BLUE)🍎 Running Swift tests...$(NC)"
	@set -o pipefail; xcodebuild test -scheme TextWarden -destination 'platform=macOS' \
		-parallel-testing-enabled NO \
		-skip-testing:TextWardenTests/GrammarAnalysisPerformanceTests \
		-skip-testing:TextWardenTests/LargeDocumentPerformanceTests \
		2>&1 | grep -E '(failed|error:|TEST SUCCEEDED|TEST FAILED)'
	@echo "$(GREEN)✅ Swift tests passed$(NC)"

test-desktop: ## Run Swift tests including visible Rewrite, Compose, and setup windows
	@TEST_RUNNER_TEXTWARDEN_TEST_DESKTOP=1 $(MAKE) test-swift

EVAL_ENGINE ?= both
grammar-eval: ## Compare grammar corrections and latency (EVAL_ENGINE=both|Harper|LanguageTool)
	@printf 'TextWarden %s, macOS %s, %s\n' "$$(git describe --always --dirty)" "$$(sw_vers -productVersion)" "$$(sysctl -n machdep.cpu.brand_string)"
	@set -eo pipefail; reference=$$(mktemp); trap 'rm -f "$$reference"' EXIT; \
		case "$(EVAL_ENGINE)" in both|Harper) (cd GrammarEngine && cargo run --quiet --locked --example grammar_reference) > "$$reference";; \
		LanguageTool) ;; *) echo "Choose EVAL_ENGINE=both, Harper or LanguageTool"; exit 2;; esac; \
		CI= CONFIGURATION=Release ./Scripts/build-rust.sh > /dev/null; \
		TEST_RUNNER_TEXTWARDEN_HARPER_REFERENCE="$$reference" TEST_RUNNER_TEXTWARDEN_GRAMMAR_EVAL="$(EVAL_ENGINE)" \
		xcodebuild test -scheme TextWarden -configuration Release ENABLE_TESTABILITY=YES \
		-destination 'platform=macOS' -parallel-testing-enabled NO -enableCodeCoverage NO \
		-only-testing:TextWardenTests/GrammarEngineComparisonTests \
		2>&1 | grep -E '^GRAMMAR-EVAL|\.xcresult$$|: error:|^error:|^Test Case .*failed|TEST (SUCCEEDED|FAILED)'

grammar-memory: ## Measure app and local server memory on the shared English corpus
	@CI= CONFIGURATION=Release ./Scripts/build-rust.sh > /dev/null
	@bash Scripts/grammar-memory.sh

harper-memory: ## Isolate stock Harper and the configured Rust analyzer without the Mac app
	@set -eo pipefail; cd $(RUST_DIR); for mode in control stock lists-off defaults; do \
		HARPER_MEMORY_MODE="$$mode" cargo test --locked --release --lib memory_tests::isolated_harper -- --exact --ignored --nocapture \
			| grep -F "HARPER-MEMORY $$mode |"; \
	done

test-e2e-tools: ## Run E2E developer-tool tests
	@python3 Scripts/e2e-state.py self-test
	@swift Scripts/macos-e2e-driver.swift self-test
	@swift Scripts/profile-cpu.swift self-test
	@python3 -B Scripts/test_cpu_check.py
	@python3 -B Scripts/test_score_writing.py
	@bash Scripts/test-release.sh

CPU_SUITE ?= smoke

cpu-benchmark: ## Record local Release CPU benchmarks (CPU_OUTPUT=new-directory)
	@test -n "$(CPU_OUTPUT)" || (echo "Set CPU_OUTPUT to a new evidence directory"; exit 2)
	@python3 -B Scripts/cpu-check.py benchmark "$(CPU_OUTPUT)"

cpu-check: ## Compare local CPU evidence (CPU_BASELINE=dir CPU_CANDIDATE=dir CPU_SUITE=benchmark|smoke|full)
	@test -n "$(CPU_BASELINE)" -a -n "$(CPU_CANDIDATE)" || (echo "Set CPU_BASELINE and CPU_CANDIDATE"; exit 2)
	@python3 -B Scripts/cpu-check.py compare "$(CPU_BASELINE)" "$(CPU_CANDIDATE)" --suite "$(CPU_SUITE)"

##@ Installation

install: ## Install TextWarden Dev in /Applications (requires build first)
	@echo "$(BLUE)📦 Installing...$(NC)"
	@set -e; APP=$$(xcodebuild -project "$(PROJECT)" -scheme "$(SCHEME)" -configuration "$(CONFIGURATION)" -showBuildSettings -json | \
		python3 -c 'import json, os, sys; settings = next(item["buildSettings"] for item in json.load(sys.stdin) if item["target"] == "$(SCHEME)"); print(os.path.join(settings["TARGET_BUILD_DIR"], settings["FULL_PRODUCT_NAME"]))'); \
	if [ ! -d "$$APP" ]; then \
		echo "$(RED)❌ Build first: make build$(NC)"; \
		exit 1; \
	fi; \
	if [ "$$(basename "$$APP")" != "$(APP_NAME)" ] || [ "$$(plutil -extract CFBundleIdentifier raw "$$APP/Contents/Info.plist")" != "$(APP_ID)" ]; then \
		echo "Refusing to install a non-Dev build"; exit 1; \
	fi; \
	for BUILT_APP in "$$(dirname "$$(dirname "$$APP")")"/*/"$(APP_NAME)"; do \
		if [ -d "$$BUILT_APP/Contents/PlugIns/TextWardenBrowserExtension.appex" ]; then \
			/System/Library/Frameworks/CoreServices.framework/Versions/Current/Frameworks/LaunchServices.framework/Versions/Current/Support/lsregister -u "$$BUILT_APP" >/dev/null 2>&1 || true; \
		fi; \
	done; \
	rm -rf "/Applications/$(APP_NAME)"; \
	cp -R "$$APP" "/Applications/$(APP_NAME)"; \
	echo "$(GREEN)✅ Installed$(NC)"

uninstall: kill ## Remove TextWarden Dev from /Applications
	@rm -rf "/Applications/$(APP_NAME)"
	@echo "$(GREEN)✅ Uninstalled$(NC)"

##@ Cleaning

clean: ## Clean Swift build
	@xcodebuild -project $(PROJECT) -scheme $(SCHEME) clean 2>&1 | grep -E "^Clean" || true
	@echo "$(GREEN)✅ Cleaned$(NC)"

clean-all: ## Clean everything (Rust + Swift + DerivedData)
	@cd $(RUST_DIR) && cargo clean
	@xcodebuild -project $(PROJECT) -scheme $(SCHEME) clean 2>&1 | grep -E "^Clean" || true
	@rm -rf ~/Library/Developer/Xcode/DerivedData/TextWarden-*
	@echo "$(GREEN)✅ All cleaned$(NC)"

##@ CI/CD

ci-check: ## Run CI checks locally (use before pushing)
	@echo "$(BLUE)━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━$(NC)"
	@echo "$(BLUE)Running CI checks...$(NC)"
	@echo "$(BLUE)━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━$(NC)"
	@echo ""
	@echo "$(YELLOW)[1/7] Checking Rust formatting...$(NC)"
	@cd $(RUST_DIR) && cargo fmt --check
	@echo "$(GREEN)✅ OK$(NC)"
	@echo ""
	@echo "$(YELLOW)[2/7] Running Clippy...$(NC)"
	@cd $(RUST_DIR) && cargo clippy --locked --all-targets -- -D warnings
	@echo "$(GREEN)✅ OK$(NC)"
	@echo ""
	@echo "$(YELLOW)[3/7] Checking Swift formatting...$(NC)"
	@swiftformat Sources Tests --lint 2>&1 || (echo "$(RED)❌ Swift formatting issues found. Run 'make fmt-swift' to fix.$(NC)" && exit 1)
	@echo "$(GREEN)✅ OK$(NC)"
	@echo ""
	@echo "$(YELLOW)[4/7] Running SwiftLint...$(NC)"
	@swiftlint lint --quiet Sources Tests
	@python3 -B Scripts/check-localizations.py
	@python3 -B Scripts/test_cpu_check.py
	@python3 -B Scripts/test_score_writing.py
	@bash Scripts/test-release.sh
	@echo "$(GREEN)✅ OK$(NC)"
	@echo ""
	@echo "$(YELLOW)[5/7] Running Rust tests...$(NC)"
	@cd $(RUST_DIR) && cargo test --locked
	@echo "$(GREEN)✅ OK$(NC)"
	@echo ""
	@echo "$(YELLOW)[6/7] Running Swift tests...$(NC)"
	@set -o pipefail; xcodebuild test -scheme TextWarden -destination 'platform=macOS' \
		-parallel-testing-enabled NO \
		-skip-testing:TextWardenTests/GrammarAnalysisPerformanceTests \
		-skip-testing:TextWardenTests/LargeDocumentPerformanceTests \
		2>&1 | grep -E '(failed|error:|TEST SUCCEEDED|TEST FAILED)'
	@echo "$(GREEN)✅ OK$(NC)"
	@echo ""
	@echo "$(YELLOW)[7/7] Building...$(NC)"
	@make -s build
	@echo ""
	@echo "$(GREEN)━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━$(NC)"
	@echo "$(GREEN)✅ All checks passed! Safe to push.$(NC)"
	@echo "$(GREEN)━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━$(NC)"

fmt: ## Format all code (Rust + Swift)
	@make -s fmt-rust
	@make -s fmt-swift

fmt-rust: ## Format Rust code
	@cd $(RUST_DIR) && cargo fmt
	@echo "$(GREEN)✅ Rust formatted$(NC)"

fmt-swift: ## Format Swift code
	@swiftformat Sources Tests
	@echo "$(GREEN)✅ Swift formatted$(NC)"

lint: ## Lint all code (Rust + Swift)
	@make -s lint-rust
	@make -s lint-swift

lint-rust: ## Run Clippy linter on Rust code
	@cd $(RUST_DIR) && cargo clippy --locked --all-targets -- -D warnings
	@echo "$(GREEN)✅ Rust lint passed$(NC)"

lint-swift: ## Run SwiftLint on Swift code
	@swiftlint lint Sources Tests
	@echo "$(GREEN)✅ Swift lint passed$(NC)"

##@ Utilities

xcode: ## Open in Xcode
	@open $(PROJECT)

reset: ## Clear TextWarden Dev preferences and local data
	@./Scripts/test-reset.sh
	@echo "$(GREEN)✅ Reset complete$(NC)"

reset-onboarding: ## Reset onboarding flag (for testing first-run experience)
	@defaults delete $(APP_ID) hasCompletedOnboarding 2>/dev/null || true
	@echo "$(GREEN)✅ Onboarding reset - restart TextWarden Dev to see onboarding$(NC)"

version: ## Show version info
	@echo "$(BLUE)Versions:$(NC)"
	@grep "CFBundleShortVersionString" Info.plist -A1 2>/dev/null | grep string | sed 's/<[^>]*>//g' | xargs echo "  App:" || echo "  App: unknown"
	@rustc --version 2>/dev/null | sed 's/rustc /  Rust: /' || echo "  Rust: not found"
	@xcodebuild -version 2>/dev/null | head -1 | sed 's/Xcode /  Xcode: /' || echo "  Xcode: not found"

clean-derived: ## Clean Xcode DerivedData
	@rm -rf ~/Library/Developer/Xcode/DerivedData/TextWarden-*
	@echo "$(GREEN)✅ DerivedData cleaned$(NC)"

##@ Releasing

# VERSION can be passed: make release VERSION=0.2.0
VERSION ?=

release: ## Build and prepare a production release (requires confirmation)
	@./Scripts/release.sh release $(VERSION)

release-alpha: ## Build alpha release (e.g., 0.2.0-alpha.1)
	@if [ -z "$(VERSION)" ]; then \
		CURRENT=$$(./Scripts/release.sh version | cut -d' ' -f1 | sed 's/-.*//'); \
		echo "$(YELLOW)Tip: make release-alpha VERSION=$${CURRENT}-alpha.1$(NC)"; \
		exit 1; \
	fi
	@./Scripts/release.sh release $(VERSION)

release-beta: ## Build beta release (e.g., 0.2.0-beta.1)
	@if [ -z "$(VERSION)" ]; then \
		CURRENT=$$(./Scripts/release.sh version | cut -d' ' -f1 | sed 's/-.*//'); \
		echo "$(YELLOW)Tip: make release-beta VERSION=$${CURRENT}-beta.1$(NC)"; \
		exit 1; \
	fi
	@./Scripts/release.sh release $(VERSION)

release-rc: ## Build release candidate (e.g., 0.2.0-rc.1)
	@if [ -z "$(VERSION)" ]; then \
		CURRENT=$$(./Scripts/release.sh version | cut -d' ' -f1 | sed 's/-.*//'); \
		echo "$(YELLOW)Tip: make release-rc VERSION=$${CURRENT}-rc.1$(NC)"; \
		exit 1; \
	fi
	@./Scripts/release.sh release $(VERSION)

release-upload: ## Upload prepared release to GitHub
	@./Scripts/release.sh upload $(VERSION)

release-notes: ## Preview user-facing release notes
	@./Scripts/release.sh notes $(VERSION)

##@ Documentation

HELP_DIR := Resources/TextWarden.help/Contents/Resources/en.lproj
HELP_TEMPLATE := Scripts/help-template.html

help-book: ## Build Help Book from markdown documentation
	@echo "$(BLUE)📚 Building Help Book...$(NC)"
	@command -v pandoc >/dev/null 2>&1 || { echo "$(RED)❌ pandoc not found. Install: brew install pandoc$(NC)"; exit 1; }
	@echo "  Converting CONFIGURATION.md..."
	@pandoc CONFIGURATION.md \
		--lua-filter=Scripts/help-links.lua \
		--from=gfm \
		--to=html5 \
		--template=$(HELP_TEMPLATE) \
		--metadata title="Configuration Guide" \
		--output=$(HELP_DIR)/configuration.html
	@echo "  Converting TROUBLESHOOTING.md..."
	@pandoc TROUBLESHOOTING.md \
		--lua-filter=Scripts/help-links.lua \
		--from=gfm \
		--to=html5 \
		--template=$(HELP_TEMPLATE) \
		--metadata title="Troubleshooting" \
		--output=$(HELP_DIR)/troubleshooting.html
	@mkdir -p $(HELP_DIR)/docs/screenshots
	@cp docs/screenshots/settings-general.webp docs/screenshots/settings-general-dark.webp \
		docs/screenshots/settings-languagetool.webp docs/screenshots/settings-languagetool-dark.webp $(HELP_DIR)/docs/screenshots/
	@python3 Scripts/localize-help.py
	@echo "  Building help index..."
	@hiutil -Caf $(HELP_DIR)/../TextWarden.helpindex $(HELP_DIR) 2>/dev/null || \
		echo "$(YELLOW)⚠ hiutil not available, skipping index$(NC)"
	@command -v hiutil >/dev/null 2>&1 || exit 0; for guide in Resources/HelpTranslations/*.json; do \
		[ -f "$$guide" ] || continue; locale=$$(basename "$$guide" .json); \
		folder="$(HELP_DIR)/../$$locale.lproj"; hiutil -Caf "$$folder/TextWarden.helpindex" "$$folder" || exit 1; \
	done
	@echo "$(GREEN)✅ Help Book built$(NC)"
