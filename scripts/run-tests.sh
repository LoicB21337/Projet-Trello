#!/bin/bash
set -euo pipefail

root="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
cd "$root"

docker compose config --quiet

python3 -m unittest discover -s backend/tests -p "test_*.py"

echo "PASS: Compose configuration and backend unit tests"
