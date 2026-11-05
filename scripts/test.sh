#!/bin/bash
# Regenerates everything, then runs every check. Prints only failures and one summary line per suite.
# With CI set, also fails when a generated file differs from the committed one — commit what this script regenerates.
set -o pipefail
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
cd "$ROOT" || exit 1
status=0
python3 -W error tools/build_params.py >/dev/null || status=1
node tools/export_default.js || status=1
python3 -W error m4l/build_device.py >/dev/null || status=1
node tests/check_es5.js | grep -E "FAIL|ALL PASS" || status=1
for f in m4l/device/*.js tools/*.js tests/*.js; do node --check "$f" || status=1; done
python3 -W error tests/test_patcher.py | grep -E "FAIL|ALL PASS" || status=1
node tests/test_core.js | grep -E "FAIL|ALL PASS" || status=1
node tests/test_syntrx.js | grep -E "FAIL|ALL PASS" || status=1
node tests/test_boppad.js | grep -E "FAIL|ALL PASS" || status=1
node tests/test_devices.js | grep -E "FAIL|ALL PASS" || status=1
if [ -n "$CI" ] && ! git diff --quiet -- shared m4l/device; then
    echo "FAIL generated files differ from the committed ones"; git diff --stat -- shared m4l/device; status=1
fi
exit $status
