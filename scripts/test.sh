#!/bin/zsh
set -eu
cd "${0:A:h:h}"
mkdir -p .build/module-cache
swiftc -target "$(uname -m)-apple-macosx${MACOSX_DEPLOYMENT_TARGET:-11.0}" -parse-as-library -module-cache-path "$PWD/.build/module-cache" \
  Sources/ClickWheel/Converter.swift \
  Sources/ClickWheel/Gamdl.swift \
  Sources/ClickWheel/IPod.swift \
  Sources/ClickWheel/AgentBridge.swift \
  Sources/ClickWheel/MusicAppBridge.swift \
  Sources/ClickWheel/IntelligenceBridge.swift \
  Sources/ClickWheel/Updater.swift \
  Sources/ClickWheel/Telemetry.swift \
  Tests/ClickWheelTests/ConverterTests.swift \
  -o .build/converter-tests
.build/converter-tests
