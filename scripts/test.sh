#!/usr/bin/env sh
set -eu
cd "$(dirname "$0")/.."
swift test --package-path ios
