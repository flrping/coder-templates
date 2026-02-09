#!/bin/sh
set -e

# Install OpenCode via npm (idempotent).
if command -v opencode >/dev/null 2>&1; then
  opencode --version
  exit 0
fi

if ! command -v npm >/dev/null 2>&1; then
  echo "npm not found on PATH; cannot install OpenCode."
  exit 1
fi

npm i -g opencode-ai

if ! command -v opencode >/dev/null 2>&1; then
  echo "OpenCode installed, but 'opencode' not found on PATH."
  exit 1
fi

opencode --version
