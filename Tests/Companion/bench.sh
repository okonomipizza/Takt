#!/bin/bash
set -eu
cd "$(dirname "$0")/../.."
bash Companion/Syntax/build.sh
syntax=.build/reader-syntax
swiftc -O -swift-version 6 -parse-as-library -DTAKT_SYNTAX -import-objc-header Companion/Syntax/Ink.h "$syntax/syntax.a" Sources/{SourceReader,LineIndex}.swift Tests/Companion/SyntaxBench.swift -o .build/bench
TAKT_SYNTAX_TEST_DIR="$PWD/$syntax" .build/bench
