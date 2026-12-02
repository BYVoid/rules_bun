#!/usr/bin/env bash
set -euo pipefail

self="$0"
runfiles_dir="${RUNFILES_DIR:-}"
manifest="${RUNFILES_MANIFEST_FILE:-}"

if [[ -n "${TEST_SRCDIR:-}" && -d "$TEST_SRCDIR/${TEST_WORKSPACE:-_main}" ]]; then
  runfiles_dir="$TEST_SRCDIR"
elif [[ -n "$runfiles_dir" && -d "$runfiles_dir" ]]; then
  :
elif [[ -n "$manifest" && -f "$manifest" ]]; then
  :
elif [[ -d "${self}.runfiles" ]]; then
  runfiles_dir="${self}.runfiles"
elif [[ -f "${self}.runfiles_manifest" ]]; then
  manifest="${self}.runfiles_manifest"
else
  echo "bun_vitest_test: unable to locate runfiles for $self" >&2
  exit 1
fi

# Bazel prefixes manifest records that need escaping with a space and encodes
# backslash/newline/space as \b/\n/\s. Decode without eval so arbitrary paths
# stay data. Results are returned in the MANIFEST_LOGICAL/PHYSICAL globals.
decode_manifest_field() {
  local encoded="$1" decoded="" char escaped i
  for ((i = 0; i < ${#encoded}; i++)); do
    char="${encoded:i:1}"
    if [[ "$char" != "\\" || $((i + 1)) -ge ${#encoded} ]]; then
      decoded+="$char"
      continue
    fi
    ((i += 1))
    escaped="${encoded:i:1}"
    case "$escaped" in
      b) decoded+="\\" ;;
      n) decoded+=$'\n' ;;
      s) decoded+=' ' ;;
      *) decoded+="\\$escaped" ;;
    esac
  done
  printf '%s' "$decoded"
}

parse_manifest_line() {
  local line="$1" record logical physical
  if [[ "$line" == ' '* ]]; then
    record="${line:1}"
    logical="${record%% *}"
    physical="${record#* }"
    MANIFEST_LOGICAL="$(decode_manifest_field "$logical")"
    MANIFEST_PHYSICAL="$(decode_manifest_field "$physical")"
  else
    MANIFEST_LOGICAL="${line%% *}"
    MANIFEST_PHYSICAL="${line#* }"
  fi
}

# Manifest lookup with ancestor fallback: directory symlinks (rules_js
# node_modules links) appear as a single directory entry, so a file inside
# one resolves via its deepest mapped ancestor plus the remaining suffix.
# Prints nothing when unmapped. Known limit: symlink entries carry their
# literal (often relative) target, so a fully tree-less run still depends on
# the bin tree being reachable — no platform this repo tests on runs that
# way; the repo's macOS/Linux test setups always materialize runfiles trees.
manifest_lookup() {
  local probe="$1" suffix="" line
  while :; do
    while IFS= read -r line; do
      parse_manifest_line "$line"
      if [[ "$MANIFEST_LOGICAL" == "$probe" ]]; then
        local physical="$MANIFEST_PHYSICAL"
        if [[ "$physical" != /* ]]; then
          physical="$(cd "$(dirname "$manifest")" && cd "$(dirname "$physical")" && pwd -P)/$(basename "$physical")"
        fi
        printf '%s%s\n' "$physical" "$suffix"
        return 0
      fi
    done < "$manifest"
    [[ "$probe" == */* ]] || return 0
    suffix="/${probe##*/}${suffix}"
    probe="${probe%/*}"
  done
}

rlocation() {
  local path="$1"
  if [[ -n "$runfiles_dir" ]]; then
    printf '%s\n' "${runfiles_dir}/${path}"
    return 0
  fi

  local result
  result="$(manifest_lookup "$path")"
  if [[ -z "$result" ]]; then
    echo "bun_vitest_test: missing runfile $path" >&2
    exit 1
  fi
  printf '%s\n' "$result"
}

# Non-exiting existence probe that works in both runfiles modes, unlike
# rlocation (which exits on a miss and, before this helper, was only guarded
# by a tree check — so manifest-only runs never saw the package-scoped
# vitest and died on targets that stage no root-level link).
runfile_exists() {
  local path="$1"
  if [[ -n "$runfiles_dir" ]]; then
    [[ -f "${runfiles_dir}/${path}" ]]
    return
  fi
  [[ -n "$(manifest_lookup "$path")" ]]
}

workspace_reference="{{WORKSPACE_REFERENCE}}"
workspace_parent_depth={{WORKSPACE_PARENT_DEPTH}}
if [[ $workspace_parent_depth -eq 0 && $workspace_reference != */package.json ]]; then
  if [[ -n "$runfiles_dir" ]]; then
    workspace="${runfiles_dir}/${workspace_reference}"
  else
    materialized_root="$(mktemp -d "${TEST_TMPDIR:-/tmp}/bun-vitest-runfiles.XXXXXX")"
    while IFS= read -r line; do
      parse_manifest_line "$line"
      logical="$MANIFEST_LOGICAL"
      physical="$MANIFEST_PHYSICAL"
      [[ "$logical" == _main/* ]] || continue
      if [[ "$physical" != /* ]]; then
        physical="$(cd "$(dirname "$manifest")" && cd "$(dirname "$physical")" && pwd -P)/$(basename "$physical")"
      fi
      destination="$materialized_root/$logical"
      mkdir -p "$(dirname "$destination")"
      ln -s "$physical" "$destination"
    done < "$manifest"
    workspace="$materialized_root/$workspace_reference"
  fi
else
  workspace="$(dirname "$(rlocation "$workspace_reference")")"
  for ((i = 0; i < workspace_parent_depth; i++)); do
    workspace="$(dirname "$workspace")"
  done
fi
bun="$(rlocation "{{BUN_PATH}}")"
vitest_package="{{VITEST_PACKAGE_DIR}}"
package_dir="{{PACKAGE_DIR}}"
configured_vitest="_main/$vitest_package/node_modules/vitest/vitest.mjs"
package_vitest="_main/${package_dir:+$package_dir/}node_modules/vitest/vitest.mjs"
root_vitest="_main/node_modules/vitest/vitest.mjs"
if [[ -n "$vitest_package" ]] && runfile_exists "$configured_vitest"; then
  vitest="$(rlocation "$configured_vitest")"
elif runfile_exists "$package_vitest"; then
  vitest="$(rlocation "$package_vitest")"
else
  vitest="$(rlocation "$root_vitest")"
fi

BUN_VITEST_RUNFILES_GUARD="$(rlocation "{{GUARD_PATH}}")"
export BUN_VITEST_RUNFILES_GUARD
cd "$workspace"

export BUN_INSTALL_NO_TRACK=1
export DO_NOT_TRACK=1
export NO_COLOR=1
export HOME="${TEST_TMPDIR:-/tmp}"
export XDG_CACHE_HOME="${TEST_TMPDIR:-/tmp}/.cache"
{{ENV}}

# With junit_xml = True, write vitest's own JUnit report (real per-test,
# millisecond durations) to the path Bazel expects, so Bazel does not fall
# back to a synthesized whole-second test.xml. {{JUNIT_REPORTERS}} is empty
# when the option is off (no behavior change) or the reporter flags when on
# (it re-adds the default console reporter for targets that set none, since
# naming --reporter=junit would otherwise drop console output).
junit_args=({{JUNIT_REPORTERS}})
if [[ -n "${XML_OUTPUT_FILE:-}" && ${#junit_args[@]} -gt 0 ]]; then
  junit_args+=("--outputFile.junit=${XML_OUTPUT_FILE}")
else
  junit_args=()
fi

exec "$bun" "$vitest" {{VITEST_ARGS}} ${junit_args[@]+"${junit_args[@]}"}
