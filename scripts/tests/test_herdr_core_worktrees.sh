#!/bin/sh
# Run the production probe and outline with a pre-2.31 Git stand-in on macOS.
set -eu
cd "$(dirname "$0")/../.."
scratch=$(mktemp -d)
trap 'rm -f "$scratch/test"; rmdir "$scratch"' EXIT

xcrun swiftc -parse-as-library \
    rootshell/Features/ProgramIdentity/ForegroundProgram.swift \
    rootshell/Features/ProgramIdentity/ProgramCatalog.swift \
    rootshell/Features/ProgramIdentity/ProgramNameNormalizer.swift \
    rootshell/Features/HerdrCore/HerdrCoreProtocol.swift \
    rootshell/Features/HerdrCore/HerdrCoreTerminalStore.swift \
    rootshell/Features/HerdrCore/HerdrCoreOutline.swift \
    rootshell/Features/HerdrCore/HerdrCoreRepositoryProbe.swift \
    scripts/tests/HerdrCoreRepositoryProbeTests.swift -o "$scratch/test"
"$scratch/test"
