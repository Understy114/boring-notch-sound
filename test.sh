#!/bin/bash
# Runs the automated tests. They only touch plain logic, so they never change this Mac's settings.
set -euo pipefail
cd "$(dirname "$0")"
export DEVELOPER_DIR=${DEVELOPER_DIR:-/Applications/Xcode.app/Contents/Developer}
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
xcrun swiftc -swift-version 5 -parse-as-library SoundMixer/{MixerModel,OutputRules}.swift Shared/*.swift TaskManager/TaskStats.swift \
    ExtraTabs/{AIStats,AlertPolicy,ClipboardStore,SessionPolicy}.swift BoringNotchXPCHelper/AIUsageLog.swift Tests/*Tests.swift -o "$work/tests"
"$work/tests"
