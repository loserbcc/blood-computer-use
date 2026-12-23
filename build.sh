#!/bin/sh
# Builds the program, and the C library with its header, into dist.
set -eu
cd "$(dirname "$0")"
mkdir -p dist
blood build cli --release -o dist/computer-use
blood build cabi --release --emit cdylib --emit-header dist/computer_use.h --rt-prefix computer_use -o dist/libcomputer_use.dylib
