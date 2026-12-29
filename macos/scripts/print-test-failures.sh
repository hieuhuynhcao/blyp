#!/bin/bash
# Prints every failed test of an .xcresult with its file, line and message. xcodebuild's own log only has the names.
set -euo pipefail
result=$1
xcrun xcresulttool get test-results tests --path "$result" \
    | jq -r '.. | objects | select(.nodeType? == "Test Case" and .result? == "Failed") | .nodeIdentifier' | sort -u \
    | while read -r test; do
        echo "✗ $test"
        xcrun xcresulttool get test-results test-details --test-id "$test" --path "$result" < /dev/null | jq -r '
            .testRuns | .. | objects
            | [.children[]? | objects | select(.nodeType == "Source Code Reference") | .sourceLocation // empty | (.filePath | split("/") | last) + ":" + (.lineNumber | tostring)] as $lines
            | select($lines | length > 0)
            | "    " + ($lines | unique | join(", ")) + "  " + .name'
    done
