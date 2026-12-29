#!/bin/bash
set -euo pipefail

cd "$(dirname "$0")/.."
python3 -m venv .build/docs-venv
.build/docs-venv/bin/python -m pip install --disable-pip-version-check zensical==0.1.8
.build/docs-venv/bin/zensical build --strict --clean
.build/docs-venv/bin/python tests/docs.py
