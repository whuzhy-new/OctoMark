#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
mkdir -p .build/checks .build/modules
stamp="${TEST_RUN:-$(date +%Y%m%d-%H%M%S)}"
if [[ ! "$stamp" =~ ^[a-zA-Z0-9_-]+$ ]]; then echo "请使用字母、数字或连字符命名测试批次。"; exit 2; fi
bin=".build/SwiftToolchain/swift-6.2.3-RELEASE-osx-package.pkg/Payload/usr/bin/swiftc"
if [[ ! -x "$bin" ]]; then bin="$(xcrun -f swiftc)"; fi
"${SWIFTC:-$bin}" -sdk "${SDKROOT:-$(xcrun --sdk macosx --show-sdk-path)}" -target "$(uname -m)-apple-macos26.0" \
    -module-cache-path .build/modules -swift-version 5 -parse-as-library Sources/Document.swift Sources/Library.swift \
    Sources/Editing.swift Sources/MarkdownCopy.swift Sources/RowSelection.swift Tests/Core.swift -o .build/test-core
.build/test-core .build | tee ".build/checks/$stamp-core.log"
if [[ "${1:-}" == "core" ]]; then exit 0; fi
bash Tools/build.sh qa
run_qa() {
    local scenario="$1" finish="$2"
    local dir="$PWD/.build/checks/$stamp-$scenario"
    shift 2
    if [[ -e "$dir" ]];then echo "需要全新测试目录 $dir"; exit 2;fi
    NSUnbufferedIO=YES OCTOMARK_TEST_HOME="$dir" "QA/OctoMark QA.app/Contents/MacOS/OctoMark QA" "$@" >"$dir.log" 2>&1 || { tail -40 "$dir.log"; return 1; }
    if ! grep -q "^$finish" "$dir.log" || grep -Eq "^(LAYOUT FAIL|FAIL )" "$dir.log";then tail -50 "$dir.log"; return 1;fi
    tail -3 "$dir.log"
}
if [[ "${1:-}" == "motion" || "${1:-}" == "tour" ]]; then
    run_qa motion "MOTION PASS" --motion
    run_qa reduced "MOTION PASS" --motion --reduce-motion
fi
if [[ "${1:-}" == "motion" ]]; then exit 0; fi
if [[ "${1:-}" == "tables" || "${1:-}" == "tour" ]]; then
    run_qa tables "TABLES PASS" --test --tables
fi
if [[ "${1:-}" == "tables" ]]; then exit 0; fi
run_qa integration "INTEGRATION PASS" --test
if [[ "${1:-}" == "tour" ]]; then
    run_qa lists "LISTS PASS" --test --lists
    run_qa tabs "TABS PASS" --tour --tabs
    run_qa tour "TOUR PASS" --tour
    run_qa theme "HEADER PASS" --tour --tabs --header
    run_qa settings "SETTINGS PASS" --tour --settings --keyboard
    run_qa styles "STYLES PASS" --tour --styles
fi
echo "通过，测试输出位于 .build/checks/$stamp-*"
