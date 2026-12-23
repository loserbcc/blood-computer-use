#!/bin/sh
# Builds the examples into build. The library has to be in dist already: see build.sh.
set -eu
cd "$(dirname "$0")/.."
mkdir -p build
blood build computer.examples.sums -o build/sums-blood
clang -Wall -Wextra -Werror examples/c/sums.c -Idist -Ldist -lcomputer_use -Wl,-rpath,@executable_path/../dist -o build/sums-c
swiftc -parse-as-library -swift-version 6 examples/swift/Sums.swift -import-objc-header dist/computer_use.h -Ldist -lcomputer_use \
  -Xlinker -rpath -Xlinker @executable_path/../dist -o build/sums-swift
