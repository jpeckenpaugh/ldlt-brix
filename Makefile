SHELL := /bin/sh
PYTHON ?= python3
NODE ?= node

.PHONY: help lean-build lean-verify lean-contract-check lean-audit lean-test \
        linux-2.6-build linux-2.6-image linux-2.6-initramfs linux-2.6-boot linux-2.6-check linux-2.6-wasm-check \
        linux-3.19-build linux-3.19-share linux-3.19-image linux-3.19-brix linux-3.19-rbrix linux-3.19-initramfs linux-3.19-boot linux-3.19-check linux-3.19-wasm-check \
        linux-4.19-build linux-4.19-share linux-4.19-image linux-4.19-initramfs linux-4.19-boot linux-4.19-check linux-4.19-wasm-check \
        linux-5.15-build linux-5.15-share linux-5.15-image linux-5.15-initramfs linux-5.15-boot linux-5.15-check linux-5.15-wasm-check \
        linux-6.19-build linux-6.19-share linux-6.19-image linux-6.19-initramfs linux-6.19-boot linux-6.19-check linux-6.19-wasm-check \
        linux-wasm linux-wasm-check linux-wasm-serve \
        opencode-relay opencode-boot opencode-wasm opencode-wasm-serve

help:
	@printf '%s\n' \
	  '  make lean-build           build Mathlib-free Lean Brix starter' \
	  '  make lean-verify          lake build + lake exe verify' \
	  '  make lean-contract-check  verify pinned source hashes/excerpts and report' \
	  '  make lean-audit           audit Lean sources for forbidden proof tokens' \
	  '  make lean-test            lean-verify + lean-contract-check + lean-audit' \
	  '  make linux-2.6-{build,boot,check}    build/boot/check Linux 2.6.39.4 (ATAGS)' \
	  '  (native -boot targets enable --net user; LINUX_NET= disables it)' \
	  '  make linux-3.19-{build,boot,check}   build/boot/check Linux 3.19.8' \
	  '  make linux-4.19-{build,boot,check}   build/boot/check Linux 4.19.325' \
	  '  make linux-5.15-{build,boot,check}   build/boot/check Linux 5.15.227' \
	  '  make linux-6.19-{build,boot,check}   build/boot/check Linux 6.19.14' \
	  '  make linux-wasm                      build the browser wasm console (3.19/4.19/5.15/6.19/2.6)' \
	  '  make linux-wasm-check                headless 3.19 browser-console boot gate' \
	  '  make linux-{2.6,4.19,5.15,6.19}-wasm-check  per-kernel headless wasm boot gates' \
	  '  make linux-wasm-serve                serve the Linux console on localhost:8080/linux/' \
	  '  make opencode-relay                  serve oc.sh + HTTP and streaming relay endpoints' \
	  '  make opencode-boot                   boot Linux 3.19 and auto-start trusted oc.sh coding agent' \
	  '  make opencode-wasm                   build the wasm console for the browser oc.sh test' \
	  '  make opencode-wasm-serve             serve oc.sh in the browser at localhost:8080/linux/?opencode=1'

## Build the Mathlib-free Lean 4 starter package (lean/lean-toolchain).
lean-build:
	cd lean && PATH="$$HOME/.elan/bin:$$PATH" lake build

## Build and run the Lean verification executable.
lean-verify: lean-build
	cd lean && PATH="$$HOME/.elan/bin:$$PATH" lake exe verify

## Verify pinned core/protocol source hashes, excerpts, and provenance report.
lean-contract-check:
	$(PYTHON) lean/scripts/check_brix_provenance.py --check

## Audit Lean sources for forbidden proof tokens.
lean-audit:
	@if grep -RnwE 'sorry|admit|native_decide|axiom|axioms' lean --include='*.lean'; then \
		echo "Forbidden proof token found in lean/**/*.lean" >&2; \
		exit 1; \
	fi
	@echo "Lean proof audit OK: no sorry/admit/native_decide/axiom/axioms"

## Build, verify, check pinned provenance, and audit the Lean starter.
lean-test: lean-verify lean-contract-check lean-audit

## Linux kernels, native boot/check, and browser wasm console.
##
## Kernel tooling and rbrix live in the sibling ldlt-arm repository; these
## targets orchestrate it from ldlt-brix. Override LDLT_ARM_DIR when ldlt-arm
## lives elsewhere. The *-boot/-check targets pack this repo's ARM Brix guest
## runner into the selected kernel's initramfs before booting/checking.
LDLT_ARM_DIR ?= ../ldlt-arm
BRIX_TARGET ?= arm-unknown-linux-musleabi
RBRIX ?= $(LDLT_ARM_DIR)/target/release/rbrix
SHARE ?= ./share
RUST_BOOT_ARGS ?=
LINUX_NET ?= user
RUST_BOOT_TIMEOUT ?= 300
LINUX_WASM_WEB ?= $(LDLT_ARM_DIR)/web/linux

BRIX_LINUX_BIN ?= build/brix-linux/brix

# --- Linux 2.6.39.4 (ATAGS, 128 MiB, no DTB) --------------------------------
LINUX_26_BUILD_DIR ?= build/linux-2.6.39
LINUX_26_IMAGE_GZ ?= $(LDLT_ARM_DIR)/web/linux/Image-2.6.39.4.gz
LINUX_26_IMAGE ?= $(LINUX_26_BUILD_DIR)/Image-2.6.39.4
LINUX_26_BASE_INITRAMFS ?= $(LDLT_ARM_DIR)/web/linux/initramfs-2.6.39.4-generic.cpio.gz
LINUX_26_INITRAMFS ?= $(LINUX_26_BUILD_DIR)/initramfs-2.6.39.4.cpio.gz
LINUX_26_INITRAMFS_BASE ?= 0x01000000
LINUX_26_CMDLINE ?= console=ttyAMA0 mem=128M rdinit=/init
LINUX_26_9P_ARGS ?= --9p $(SHARE) --9p-tag share
LINUX_26_MAX_STEPS ?= 0

linux-2.6-build:
	sh "$(LDLT_ARM_DIR)/misc/linux-2.6.39/build.sh"

$(LINUX_26_IMAGE): $(LINUX_26_IMAGE_GZ)
	@mkdir -p "$(dir $@)"
	gzip -dc "$<" > "$@.tmp"
	mv "$@.tmp" "$@"

linux-2.6-image: $(LINUX_26_IMAGE)

linux-2.6-initramfs: linux-3.19-brix
	@mkdir -p "$(LINUX_26_BUILD_DIR)"
	BRIX_BIN="$(BRIX_LINUX_BIN)" BRIX_INITRAMFS_OUT="$(LINUX_26_INITRAMFS)" \
	  sh "$(LDLT_ARM_DIR)/scripts/pack-brix-initramfs.sh" \
	     "$(BRIX_LINUX_BIN)" "$(LINUX_26_BASE_INITRAMFS)"

linux-2.6-boot: linux-3.19-share linux-2.6-image linux-2.6-initramfs linux-3.19-rbrix
	"$(RBRIX)" --boot --atags \
	  --image "$(LINUX_26_IMAGE)" \
	  --initramfs "$(LINUX_26_INITRAMFS)" \
	  --initramfs-base "$(LINUX_26_INITRAMFS_BASE)" \
	  --cmdline "$(LINUX_26_CMDLINE)" \
	  --max-steps "$(LINUX_26_MAX_STEPS)" \
	  $(if $(strip $(LINUX_NET)),--net $(LINUX_NET)) \
	  $(LINUX_26_9P_ARGS) $(RUST_BOOT_ARGS)

linux-2.6-check: linux-3.19-share linux-2.6-image linux-2.6-initramfs linux-3.19-rbrix
	$(PYTHON) scripts/rust_boot_check.py --timeout $${RUST_BOOT_TIMEOUT:-300} \
	  --rbrix "$(RBRIX)" --atags --cmdline "$(LINUX_26_CMDLINE)" \
	  --image "$(LINUX_26_IMAGE)" \
	  --initramfs "$(LINUX_26_INITRAMFS)" \
	  --initramfs-base "$(LINUX_26_INITRAMFS_BASE)" \
	  --max-steps "$(LINUX_26_MAX_STEPS)" $(LINUX_26_9P_ARGS)

# --- Linux 3.19.8 (DTB, 8 MiB initramfs base) --------------------------------
LINUX_319_BUILD_DIR ?= build/linux-3.19
LINUX_319_IMAGE_GZ ?= $(LDLT_ARM_DIR)/web/linux/Image-3.19.8.gz
LINUX_319_IMAGE ?= $(LINUX_319_BUILD_DIR)/Image-3.19.8
LINUX_319_DTB ?= $(LDLT_ARM_DIR)/web/linux/vexpress-brix-3.19.dtb
LINUX_319_BASE_INITRAMFS ?= $(LDLT_ARM_DIR)/web/linux/initramfs-3.19.8-generic.cpio.gz
LINUX_319_INITRAMFS ?= $(LINUX_319_BUILD_DIR)/initramfs-3.19.8.cpio.gz
LINUX_319_INITRAMFS_BASE ?= 0x00800000
LINUX_319_SHARE ?= $(SHARE)
LINUX_319_9P_ARGS ?= --9p $(LINUX_319_SHARE) --9p-tag share
LINUX_319_MAX_STEPS ?= 0

linux-3.19-build:
	sh "$(LDLT_ARM_DIR)/misc/linux-3.19/build.sh"

linux-3.19-share:
	@if [ -n "$(LINUX_319_SHARE)" ]; then \
	    mkdir -p "$(LINUX_319_SHARE)"; \
	    chmod 0755 "$(LINUX_319_SHARE)"; \
	fi

$(LINUX_319_IMAGE): $(LINUX_319_IMAGE_GZ)
	@mkdir -p "$(dir $@)"
	gzip -dc "$<" > "$@.tmp"
	mv "$@.tmp" "$@"

linux-3.19-image: $(LINUX_319_IMAGE)

linux-3.19-brix:
	BRIX_TARGET="$(BRIX_TARGET)" sh crates/ldlt-brix-linux/build.sh "$(BRIX_LINUX_BIN)"

linux-3.19-rbrix:
	cargo build --release --manifest-path "$(LDLT_ARM_DIR)/Cargo.toml" -p rbrix

linux-3.19-initramfs: linux-3.19-brix
	@mkdir -p "$(LINUX_319_BUILD_DIR)"
	BRIX_BIN="$(BRIX_LINUX_BIN)" BRIX_INITRAMFS_OUT="$(LINUX_319_INITRAMFS)" \
	  sh "$(LDLT_ARM_DIR)/scripts/pack-brix-initramfs.sh" \
	     "$(BRIX_LINUX_BIN)" "$(LINUX_319_BASE_INITRAMFS)"

linux-3.19-boot: linux-3.19-share linux-3.19-image linux-3.19-initramfs linux-3.19-rbrix
	"$(RBRIX)" --boot \
	  --image "$(LINUX_319_IMAGE)" \
	  --dtb "$(LINUX_319_DTB)" \
	  --initramfs "$(LINUX_319_INITRAMFS)" \
	  --initramfs-base "$(LINUX_319_INITRAMFS_BASE)" \
	  --max-steps "$(LINUX_319_MAX_STEPS)" \
	  $(if $(strip $(LINUX_NET)),--net $(LINUX_NET)) \
	  $(LINUX_319_9P_ARGS) $(RUST_BOOT_ARGS)

linux-3.19-check: linux-3.19-share linux-3.19-image linux-3.19-initramfs linux-3.19-rbrix
	$(PYTHON) scripts/rust_boot_check.py --timeout $${RUST_BOOT_TIMEOUT:-300} \
	  --rbrix "$(RBRIX)" \
	  --image "$(LINUX_319_IMAGE)" --dtb "$(LINUX_319_DTB)" \
	  --initramfs "$(LINUX_319_INITRAMFS)" \
	  --initramfs-base "$(LINUX_319_INITRAMFS_BASE)" \
	  --max-steps "$(LINUX_319_MAX_STEPS)" $(LINUX_319_9P_ARGS)

# --- Linux 4.19.325 (DTB, 16 MiB initramfs base) ----------------------------
LINUX_419_BUILD_DIR ?= build/linux-4.19
LINUX_419_IMAGE_GZ ?= $(LDLT_ARM_DIR)/web/linux/Image-4.19.325.gz
LINUX_419_IMAGE ?= $(LINUX_419_BUILD_DIR)/Image-4.19.325
LINUX_419_DTB ?= $(LDLT_ARM_DIR)/web/linux/vexpress-brix-4.19.dtb
LINUX_419_BASE_INITRAMFS ?= $(LDLT_ARM_DIR)/web/linux/initramfs-4.19.325-generic.cpio.gz
LINUX_419_INITRAMFS ?= $(LINUX_419_BUILD_DIR)/initramfs-4.19.325.cpio.gz
LINUX_419_INITRAMFS_BASE ?= 0x01000000
LINUX_419_SHARE ?= $(SHARE)
LINUX_419_9P_ARGS ?= --9p $(LINUX_419_SHARE) --9p-tag share
LINUX_419_MAX_STEPS ?= 0

linux-4.19-build:
	sh "$(LDLT_ARM_DIR)/misc/linux-4.19/build.sh"

linux-4.19-share:
	@if [ -n "$(LINUX_419_SHARE)" ]; then \
	    mkdir -p "$(LINUX_419_SHARE)"; \
	    chmod 0755 "$(LINUX_419_SHARE)"; \
	fi

$(LINUX_419_IMAGE): $(LINUX_419_IMAGE_GZ)
	@mkdir -p "$(dir $@)"
	gzip -dc "$<" > "$@.tmp"
	mv "$@.tmp" "$@"

linux-4.19-image: $(LINUX_419_IMAGE)

linux-4.19-initramfs: linux-3.19-brix
	@mkdir -p "$(LINUX_419_BUILD_DIR)"
	BRIX_BIN="$(BRIX_LINUX_BIN)" BRIX_INITRAMFS_OUT="$(LINUX_419_INITRAMFS)" \
	  sh "$(LDLT_ARM_DIR)/scripts/pack-brix-initramfs.sh" \
	     "$(BRIX_LINUX_BIN)" "$(LINUX_419_BASE_INITRAMFS)"

linux-4.19-boot: linux-4.19-share linux-4.19-image linux-4.19-initramfs linux-3.19-rbrix
	"$(RBRIX)" --boot \
	  --image "$(LINUX_419_IMAGE)" \
	  --dtb "$(LINUX_419_DTB)" \
	  --initramfs "$(LINUX_419_INITRAMFS)" \
	  --initramfs-base "$(LINUX_419_INITRAMFS_BASE)" \
	  --max-steps "$(LINUX_419_MAX_STEPS)" \
	  $(if $(strip $(LINUX_NET)),--net $(LINUX_NET)) \
	  $(LINUX_419_9P_ARGS) $(RUST_BOOT_ARGS)

linux-4.19-check: linux-4.19-share linux-4.19-image linux-4.19-initramfs linux-3.19-rbrix
	$(PYTHON) scripts/rust_boot_check.py --timeout $${RUST_BOOT_TIMEOUT:-300} \
	  --rbrix "$(RBRIX)" \
	  --image "$(LINUX_419_IMAGE)" --dtb "$(LINUX_419_DTB)" \
	  --initramfs "$(LINUX_419_INITRAMFS)" \
	  --initramfs-base "$(LINUX_419_INITRAMFS_BASE)" \
	  --max-steps "$(LINUX_419_MAX_STEPS)" $(LINUX_419_9P_ARGS)

# --- Linux 5.15.227 (DTB, 16 MiB initramfs base) ----------------------------
LINUX_515_BUILD_DIR ?= build/linux-5.15
LINUX_515_IMAGE_GZ ?= $(LDLT_ARM_DIR)/web/linux/Image-5.15.227.gz
LINUX_515_IMAGE ?= $(LINUX_515_BUILD_DIR)/Image-5.15.227
LINUX_515_DTB ?= $(LDLT_ARM_DIR)/web/linux/vexpress-brix-5.15.dtb
LINUX_515_BASE_INITRAMFS ?= $(LDLT_ARM_DIR)/web/linux/initramfs-5.15.227-generic.cpio.gz
LINUX_515_INITRAMFS ?= $(LINUX_515_BUILD_DIR)/initramfs-5.15.227.cpio.gz
LINUX_515_INITRAMFS_BASE ?= 0x01000000
LINUX_515_SHARE ?= $(SHARE)
LINUX_515_9P_ARGS ?= --9p $(LINUX_515_SHARE) --9p-tag share
LINUX_515_MAX_STEPS ?= 0

linux-5.15-build:
	sh "$(LDLT_ARM_DIR)/misc/linux-5.15/build.sh"

linux-5.15-share:
	@if [ -n "$(LINUX_515_SHARE)" ]; then \
	    mkdir -p "$(LINUX_515_SHARE)"; \
	    chmod 0755 "$(LINUX_515_SHARE)"; \
	fi

$(LINUX_515_IMAGE): $(LINUX_515_IMAGE_GZ)
	@mkdir -p "$(dir $@)"
	gzip -dc "$<" > "$@.tmp"
	mv "$@.tmp" "$@"

linux-5.15-image: $(LINUX_515_IMAGE)

linux-5.15-initramfs: linux-3.19-brix
	@mkdir -p "$(LINUX_515_BUILD_DIR)"
	BRIX_BIN="$(BRIX_LINUX_BIN)" BRIX_INITRAMFS_OUT="$(LINUX_515_INITRAMFS)" \
	  sh "$(LDLT_ARM_DIR)/scripts/pack-brix-initramfs.sh" \
	     "$(BRIX_LINUX_BIN)" "$(LINUX_515_BASE_INITRAMFS)"

linux-5.15-boot: linux-5.15-share linux-5.15-image linux-5.15-initramfs linux-3.19-rbrix
	"$(RBRIX)" --boot \
	  --image "$(LINUX_515_IMAGE)" \
	  --dtb "$(LINUX_515_DTB)" \
	  --initramfs "$(LINUX_515_INITRAMFS)" \
	  --initramfs-base "$(LINUX_515_INITRAMFS_BASE)" \
	  --max-steps "$(LINUX_515_MAX_STEPS)" \
	  $(if $(strip $(LINUX_NET)),--net $(LINUX_NET)) \
	  $(LINUX_515_9P_ARGS) $(RUST_BOOT_ARGS)

linux-5.15-check: linux-5.15-share linux-5.15-image linux-5.15-initramfs linux-3.19-rbrix
	$(PYTHON) scripts/rust_boot_check.py --timeout $${RUST_BOOT_TIMEOUT:-300} \
	  --rbrix "$(RBRIX)" \
	  --image "$(LINUX_515_IMAGE)" --dtb "$(LINUX_515_DTB)" \
	  --initramfs "$(LINUX_515_INITRAMFS)" \
	  --initramfs-base "$(LINUX_515_INITRAMFS_BASE)" \
	  --max-steps "$(LINUX_515_MAX_STEPS)" $(LINUX_515_9P_ARGS)

# --- Linux 6.19.14 (DTB, 16 MiB initramfs base) -----------------------------
LINUX_619_BUILD_DIR ?= build/linux-6.19
LINUX_619_IMAGE_GZ ?= $(LDLT_ARM_DIR)/web/linux/Image-6.19.14.gz
LINUX_619_IMAGE ?= $(LINUX_619_BUILD_DIR)/Image-6.19.14
LINUX_619_DTB ?= $(LDLT_ARM_DIR)/web/linux/vexpress-brix-6.19.dtb
LINUX_619_BASE_INITRAMFS ?= $(LDLT_ARM_DIR)/web/linux/initramfs-6.19.14-generic.cpio.gz
LINUX_619_INITRAMFS ?= $(LINUX_619_BUILD_DIR)/initramfs-6.19.14.cpio.gz
LINUX_619_INITRAMFS_BASE ?= 0x01000000
LINUX_619_SHARE ?= $(SHARE)
LINUX_619_9P_ARGS ?= --9p $(LINUX_619_SHARE) --9p-tag share
LINUX_619_MAX_STEPS ?= 0

linux-6.19-build:
	sh "$(LDLT_ARM_DIR)/misc/linux-6.19/build.sh"

linux-6.19-share:
	@if [ -n "$(LINUX_619_SHARE)" ]; then \
	    mkdir -p "$(LINUX_619_SHARE)"; \
	    chmod 0755 "$(LINUX_619_SHARE)"; \
	fi

$(LINUX_619_IMAGE): $(LINUX_619_IMAGE_GZ)
	@mkdir -p "$(dir $@)"
	gzip -dc "$<" > "$@.tmp"
	mv "$@.tmp" "$@"

linux-6.19-image: $(LINUX_619_IMAGE)

linux-6.19-initramfs: linux-3.19-brix
	@mkdir -p "$(LINUX_619_BUILD_DIR)"
	BRIX_BIN="$(BRIX_LINUX_BIN)" BRIX_INITRAMFS_OUT="$(LINUX_619_INITRAMFS)" \
	  sh "$(LDLT_ARM_DIR)/scripts/pack-brix-initramfs.sh" \
	     "$(BRIX_LINUX_BIN)" "$(LINUX_619_BASE_INITRAMFS)"

linux-6.19-boot: linux-6.19-share linux-6.19-image linux-6.19-initramfs linux-3.19-rbrix
	"$(RBRIX)" --boot \
	  --image "$(LINUX_619_IMAGE)" \
	  --dtb "$(LINUX_619_DTB)" \
	  --initramfs "$(LINUX_619_INITRAMFS)" \
	  --initramfs-base "$(LINUX_619_INITRAMFS_BASE)" \
	  --max-steps "$(LINUX_619_MAX_STEPS)" \
	  $(if $(strip $(LINUX_NET)),--net $(LINUX_NET)) \
	  $(LINUX_619_9P_ARGS) $(RUST_BOOT_ARGS)

linux-6.19-check: linux-6.19-share linux-6.19-image linux-6.19-initramfs linux-3.19-rbrix
	$(PYTHON) scripts/rust_boot_check.py --timeout $${RUST_BOOT_TIMEOUT:-300} \
	  --rbrix "$(RBRIX)" \
	  --image "$(LINUX_619_IMAGE)" --dtb "$(LINUX_619_DTB)" \
	  --initramfs "$(LINUX_619_INITRAMFS)" \
	  --initramfs-base "$(LINUX_619_INITRAMFS_BASE)" \
	  --max-steps "$(LINUX_619_MAX_STEPS)" $(LINUX_619_9P_ARGS)

# --- Browser wasm console (assets and wasm crate live in ldlt-arm) ----------
linux-wasm:
	sh "$(LDLT_ARM_DIR)/web/linux/build.sh"

linux-wasm-check: linux-wasm
	$(NODE) "$(LDLT_ARM_DIR)/scripts/linux-wasm-check.mjs" --dir "$(LINUX_WASM_WEB)" --kernel 3.19

linux-3.19-wasm-check: linux-wasm
	$(NODE) "$(LDLT_ARM_DIR)/scripts/linux-wasm-check.mjs" --dir "$(LINUX_WASM_WEB)" --kernel 3.19

linux-4.19-wasm-check: linux-wasm
	$(NODE) "$(LDLT_ARM_DIR)/scripts/linux-wasm-check.mjs" --dir "$(LINUX_WASM_WEB)" --kernel 4.19

linux-5.15-wasm-check: linux-wasm
	$(NODE) "$(LDLT_ARM_DIR)/scripts/linux-wasm-check.mjs" --dir "$(LINUX_WASM_WEB)" --kernel 5.15

linux-6.19-wasm-check: linux-wasm
	$(NODE) "$(LDLT_ARM_DIR)/scripts/linux-wasm-check.mjs" --dir "$(LINUX_WASM_WEB)" --kernel 6.19

linux-2.6-wasm-check: linux-wasm
	$(NODE) "$(LDLT_ARM_DIR)/scripts/linux-wasm-check.mjs" --dir "$(LINUX_WASM_WEB)" --kernel 2.6

linux-wasm-serve: linux-wasm
	sh "$(LDLT_ARM_DIR)/web/linux/serve.sh" $${LINUX_WASM_PORT:-8080}

# --- OpenCode relay / oc.sh bridge ------------------------------------------
OPENCODE_ENV_FILE ?= .env
OPENCODE_RELAY_SCRIPT ?= scripts/opencode-relay.mjs
OPENCODE_OC_URL ?= http://10.0.2.2:8765/oc.sh
OPENCODE_TRANSPORT ?= stream
OPENCODE_UI ?= tui
OPENCODE_AGENT ?= 1
OPENCODE_WASM_PORT ?= 8080

opencode-relay:
	@if ! command -v node >/dev/null 2>&1; then \
	    printf 'opencode-relay: node is required (Node.js 18+)\n' >&2; \
	    exit 1; \
	fi
	@if [ -z "$$OPENCODE_API_KEY" ] && [ ! -f "$(OPENCODE_ENV_FILE)" ]; then \
	    printf '%s\n' \
	      'opencode-relay: missing $(OPENCODE_ENV_FILE)' \
	      '  cp .env.example .env && chmod 600 .env' \
	      '  edit .env and set OPENCODE_API_KEY' >&2; \
	    exit 1; \
	fi
	OPENCODE_ENV_FILE="$(OPENCODE_ENV_FILE)" node "$(OPENCODE_RELAY_SCRIPT)"

opencode-boot: linux-3.19-share linux-3.19-image linux-3.19-initramfs linux-3.19-rbrix
	$(PYTHON) scripts/opencode-boot.py \
	  --rbrix "$(RBRIX)" \
	  --image "$(LINUX_319_IMAGE)" \
	  --dtb "$(LINUX_319_DTB)" \
	  --initramfs "$(LINUX_319_INITRAMFS)" \
	  --initramfs-base "$(LINUX_319_INITRAMFS_BASE)" \
	  --9p "$(LINUX_319_SHARE)" \
	  --9p-tag share \
	  --oc-url "$(OPENCODE_OC_URL)" \
	  --oc-transport "$(OPENCODE_TRANSPORT)" \
	  --oc-ui "$(OPENCODE_UI)" \
	  --oc-agent "$(OPENCODE_AGENT)" \
	  --net "$(LINUX_NET)" \
	  $(if $(RUST_BOOT_ARGS),-- $(RUST_BOOT_ARGS))

opencode-wasm: linux-wasm

opencode-wasm-serve: opencode-wasm
	LINUX_WASM_WEB="$(LINUX_WASM_WEB)" \
	OPENCODE_WASM_PORT="$(OPENCODE_WASM_PORT)" \
	node scripts/opencode-wasm-serve.mjs
