#!/usr/bin/env bash
# Runs the headless sim tests. Fails on a failed assert OR any GDScript error (Godot keeps going after those).
set -o pipefail
cd "$(dirname "$0")/.."
GODOT="${GODOT:-godot}"
"$GODOT" --headless --import >/dev/null 2>&1 || true
"$GODOT" --headless --path . -s res://tests/test_sim.gd 2>&1 | tee /tmp/godot-test.log
code=$?
if grep -q "SCRIPT ERROR\|Parse Error" /tmp/godot-test.log; then echo "GDScript errors above"; exit 1; fi
exit $code
