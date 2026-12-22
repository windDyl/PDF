#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")"

TEST_BIN="/tmp/PDFStudioAcceptanceTests"
rm -f "$TEST_BIN"

echo "==> 编译自动化 Mock 验收测试套件"
SOURCES=$(ls Sources/*.swift | grep -v 'Sources/main.swift')
swiftc -Onone \
  -target arm64-apple-macosx13.0 \
  -framework AppKit \
  -framework PDFKit \
  -framework Vision \
  -framework Quartz \
  $SOURCES \
  Tests/*.swift \
  -o "$TEST_BIN"

echo "==> 运行全部 Mock 功能验证与验收用例"
"$TEST_BIN"
