#!/bin/sh
# Assemble both levels/CPUs, run their real editor key-reader code with the open
# standalone CPU core from an fm11-emulator checkout.
set -eu
ROOT=$(CDPATH= cd -- "$(dirname -- "$0")/../.." && pwd)
EMU=$(CDPATH= cd -- "${1:?usage: $0 /path/to/fm11-emulator}" && pwd)
CORE="$EMU/third_party/mame6x09"
TMP=$(mktemp -d)
trap 'rm -rf "$TMP"' EXIT HUP INT TERM
for cpu in m6809 hd6309; do
    python3 "$CORE/standalone/generate.py" "$CORE/upstream/m6809make.py" \
        "$CORE/standalone/$cpu.lst" "$TMP/fm11_$cpu.hxx"
done
"${CXX:-c++}" -std=c++17 -O2 -I"$CORE/standalone" -I"$TMP" -I"$EMU/src/core" -I"$EMU/src/boards" \
    "$ROOT/scripts/fm11/test-editkeys.cpp" \
    "$CORE/standalone/Six09Core.cpp" "$CORE/standalone/Six09Enhanced.cpp" \
    -o "$TMP/test"
for level in 1 2; do
    FM="$ROOT/level$level/fm11"
    for cpu in 6809 6309; do
        h=0
        if [ "$cpu" = 6309 ]; then h=1; fi
        for app in minted ded; do
            lwasm --"$cpu" --format=os9 \
                --pragma=pcaspcr,nosymbolcase,condundefzero,undefextern,dollarnotlocal,noforwardrefmax \
                --includedir="$FM" --includedir="$ROOT/defs" \
                -Dfm11=1 -DH6309="$h" \
                --symbol-dump="$TMP/editor.sym" --output="$TMP/editor.bin" \
                "$ROOT/level1/fm11/cmds/$app.asm"
            echo "Level $level:"
            "$TMP/test" "$TMP/editor.bin" "$TMP/editor.sym" "$cpu" "$app"
        done
    done
done
