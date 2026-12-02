#!/usr/bin/env bash
set -euo pipefail

output="$($TEST_SRCDIR/_main/tests/plugin_smoke_bin)"
[[ "$output" == "plugin-ok" ]] || {
  echo "unexpected plugin smoke output: $output" >&2
  exit 1
}
