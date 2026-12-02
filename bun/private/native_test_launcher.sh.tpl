#!/usr/bin/env bash
set -euo pipefail
if [[ ! -d "${TEST_SRCDIR:?bun_test requires TEST_SRCDIR}/${TEST_WORKSPACE:?}" ]]; then
  echo "bun_test requires a materialized Bazel runfiles tree (use --enable_runfiles)" >&2
  exit 1
fi
: "${TEST_TMPDIR:?bun_test requires TEST_TMPDIR}"
cd "$TEST_SRCDIR/$TEST_WORKSPACE"
export HOME="$TEST_TMPDIR" XDG_CACHE_HOME="$TEST_TMPDIR/.cache"
export BUN_INSTALL_NO_TRACK=1 DO_NOT_TRACK=1 NO_COLOR=1
exec {{BUN}} --no-install {{STAGE_TEST}} {{TESTS}} -- "$@"
