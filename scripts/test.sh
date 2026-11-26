#!/usr/bin/env bash
# Runs the unit tests. With only the Command Line Tools, plain `swift test` intermittently fails with
# "plugin for module 'TestingMacros' not found", so the plugin folder is passed explicitly.
set -euo pipefail
cd "$(dirname "$0")/.."
PLUGINS="$(xcode-select -p)/usr/lib/swift/host/plugins/testing"
if [[ -d "$PLUGINS" ]]; then
    exec swift test -Xswiftc -plugin-path -Xswiftc "$PLUGINS" "$@"
fi
exec swift test "$@"
