#!/usr/bin/env bash
set -euo pipefail
# Fetch directly from the canonical upstream project; file is intentionally
# not vendored to avoid presenting an unverified reconstructed CPU as genuine.
test ! -e vendor/picorv32.v || { echo "vendor/picorv32.v already exists"; exit 0; }
curl --fail --location --show-error --output vendor/picorv32.v \
    https://raw.githubusercontent.com/YosysHQ/picorv32/main/picorv32.v
echo "Fetched vendor/picorv32.v — review upstream licensing before distributing."
