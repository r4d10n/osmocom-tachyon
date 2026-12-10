# Default goal is the unit tests. A full Osmocom build is long and needs
# the network; do not run it just because someone typed `make`.
.DEFAULT_GOAL := test

ROOT := $(abspath $(dir $(lastword $(MAKEFILE_LIST))))

.PHONY: test fetch build check-patch

test:
	cd "$(ROOT)" && python3 -m unittest discover -s tests -v

fetch:
	bash "$(ROOT)/scripts/fetch.sh"

build:
	bash "$(ROOT)/scripts/build.sh"

check-patch:
	@if [ -d "$(ROOT)/src/osmo-trx" ]; then \
		patch --batch --dry-run -p1 -d "$(ROOT)/src/osmo-trx" -i "$(ROOT)/patches/osmo-trx/0001-uhd-soapytachyon.patch"; \
	else \
		echo "src/osmo-trx not present; skip patch dry-run"; \
	fi
