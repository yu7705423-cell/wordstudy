#!/bin/bash
# CI 与本地共用：生成词典、生成 Xcode 工程。
set -euo pipefail
cd "$(dirname "$0")/.."
python3 scripts/build_dict.py
if ! command -v xcodegen >/dev/null; then
  brew install xcodegen
fi
xcodegen generate
