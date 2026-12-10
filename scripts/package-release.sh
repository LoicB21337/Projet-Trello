#!/bin/bash
set -euo pipefail

root="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
cd "$root"

archive="Projet-Trello-Partie-II.zip"
rm -f "$archive"
zip -r "$archive" \
  backend frontend mongo scripts docs \
  compose.yml README.md .env.example \
  -x "*/__pycache__/*" "*/node_modules/*" "*/.venv/*" "*.pyc" "*.pdf"

echo "$archive"
