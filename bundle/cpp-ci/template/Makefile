SHELL := /bin/bash
# 通用 C/C++ CI（配置见 ci.conf；流程见 docs/16-通用C-CPP-CI.md）
.PHONY: all ci fast full all-lanes proof compilers cross test sanitize lint format coverage clean report

all: ci

ci: fast        # PR 默认档位

fast:
	bash scripts/run_ci.sh fast

full:
	bash scripts/run_ci.sh full

all-lanes:
	bash scripts/run_ci.sh all

proof:
	bash scripts/run_ci.sh proof

compilers:
	bash scripts/run_ci.sh compilers

cross:
	bash scripts/run_ci.sh cross

test:
	bash scripts/run_ci.sh test

sanitize:
	bash scripts/run_ci.sh sanitize

lint:
	bash scripts/run_ci.sh lint

format:
	bash scripts/run_ci.sh format

coverage:
	bash scripts/run_ci.sh coverage

report:
	python3 scripts/aggregate.py

clean:
	rm -rf build build-* reports .cache
