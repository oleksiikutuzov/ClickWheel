#!/bin/zsh
set -eu
cd "${0:A:h:h}"
mkdir -p .build/module-cache
swiftc -parse-as-library -module-cache-path "$PWD/.build/module-cache" \
  Sources/GrooveDock/Converter.swift \
  Sources/GrooveDock/Gamdl.swift \
  Sources/GrooveDock/IPod.swift \
  Sources/GrooveDock/AgentBridge.swift \
  Sources/GrooveDock/MusicAppBridge.swift \
  Sources/GrooveDock/IntelligenceBridge.swift \
  Tests/GrooveDockTests/ConverterTests.swift \
  -o .build/converter-tests
.build/converter-tests
