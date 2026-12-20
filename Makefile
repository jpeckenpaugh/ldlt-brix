SHELL := /bin/sh
PYTHON ?= python3

.PHONY: help lean-build lean-verify lean-contract-check lean-audit lean-test

help:
	@printf '%s\n' \
	  '  make lean-build           build Mathlib-free Lean Brix starter' \
	  '  make lean-verify          lake build + lake exe verify' \
	  '  make lean-contract-check  verify pinned source hashes/excerpts and report' \
	  '  make lean-audit           audit Lean sources for forbidden proof tokens' \
	  '  make lean-test            lean-verify + lean-contract-check + lean-audit'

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
