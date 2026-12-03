#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")"
if [ ! -x wandr_backend/.venv/bin/python ]; then
  python3 -m venv wandr_backend/.venv
fi
if ! wandr_backend/.venv/bin/python -c 'import flask, flask_sqlalchemy' >/dev/null 2>&1; then
  wandr_backend/.venv/bin/python -m pip install -r wandr_backend/requirements.txt
fi
exec wandr_backend/.venv/bin/python wandr_backend/presentation.py "$@"
