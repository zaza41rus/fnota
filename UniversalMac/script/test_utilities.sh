#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
mkdir -p dist.noindex
# Exercise timers without sending leases to the installed privileged helper.
cat >dist.noindex/LidStub.swift <<'SWIFT'
@MainActor final class ClosedLidController {
 func request(_ awake:Bool,remaining:Double?=nil) {}
}
SWIFT
set -e
function runcheck() {
 local name="$1"
 shift
 swiftc "$@" "Tests/${name}Smoke.swift" -o "dist.noindex/$name"
 "dist.noindex/$name"
}
runcheck Utilities Services/RuSwitcher/KeyMapping.swift Models/CodexUsageSnapshot.swift
runcheck FormatAdapter Services/FormatAdapter.swift
runcheck StatusLimitsImage Services/StatusLimitsImage.swift
runcheck InferenceChunks Models/InferenceChunks.swift
runcheck BrowserScript Services/{BrowserTranslation,Localization}.swift Models/ModelManifest.swift
runcheck FnGesture Models/FnGesture.swift
runcheck ClosedLidLease Helper/LeasePolicy.swift
runcheck PermissionDiagnostics Services/{BrowserTranslation,PermissionDiagnostics,Localization}.swift Models/ModelManifest.swift
runcheck DictationCorrection Models/DictationCorrection.swift
runcheck CaptionText Models/CaptionText.swift
runcheck Dictation Services/{SelectionBridge,Overlay,Localization}.swift Models/DictationCorrection.swift
swiftc -parse-as-library Tests/BrowserToggleSmoke.swift -o dist.noindex/browser
dist.noindex/browser Resources/browserTranslation.js
runcheck Countdown Services/{SleepController,Localization}.swift dist.noindex/LidStub.swift
runcheck SleepPolicy Services/{SleepController,Localization}.swift dist.noindex/LidStub.swift
runcheck SettingsWindow Services/SelectionBridge.swift Models/DictationCorrection.swift
