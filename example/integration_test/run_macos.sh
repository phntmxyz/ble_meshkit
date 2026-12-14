#!/usr/bin/env bash
# Runs an integration test of the example app on this Mac and exits with 0 when every test passed.
#
#   integration_test/run_macos.sh integration_test/oob_provisioning_test.dart --dart-define=FBM_CONSOLE=/dev/cu.usbmodem…
#
# `flutter test -d macos` starts the app as a child of the calling process, so macOS checks the Bluetooth permission
# against that process, a terminal or an agent, which has no Bluetooth usage description and gets the app killed.
# This script builds the test as the app and starts it with `open`, which makes the app responsible for itself.
# The test output goes to stdout, the first run of a new build asks once for the Bluetooth permission.
set -euo pipefail

if [[ $# -lt 1 ]]; then
  echo "usage: $0 <integration test> [flutter build arguments]" >&2
  exit 2
fi
target=$1
shift

cd "$(dirname "$0")/.."
flutter=(puro flutter)
"${flutter[@]}" build macos --debug -t "$target" "$@"

app=build/macos/Build/Products/Debug/ble_meshkit_example.app
log=$(mktemp -t ble_meshkit_integration_test)
open -n --stdout "$log" --stderr "$log" "$app"
pid=""
for _ in $(seq 1 50); do
  pid=$(pgrep -n -f "$app/Contents/MacOS/ble_meshkit_example" || true)
  [[ -n $pid ]] && break
  sleep 0.2
done
if [[ -z $pid ]]; then
  echo "the app did not start" >&2
  exit 1
fi

# The app keeps running after the tests, the summary line of the reporter ends the run.
tail -n +1 -f "$log" &
tail_pid=$!
trap 'kill "$pid" "$tail_pid" 2>/dev/null || true; rm -f "$log"' EXIT
while kill -0 "$pid" 2>/dev/null; do
  if grep -q "All tests passed!" "$log"; then
    exit 0
  fi
  if grep -q "Some tests failed." "$log"; then
    exit 1
  fi
  sleep 1
done
echo "the app quit before the tests finished" >&2
exit 1
