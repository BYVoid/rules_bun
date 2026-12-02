#!/usr/bin/env bash
set -euo pipefail

self="$0"
runfiles_dir="${RUNFILES_DIR:-}"
manifest="${RUNFILES_MANIFEST_FILE:-}"

if [[ -n "$runfiles_dir" && -d "$runfiles_dir" ]]; then
  manifest=""
elif [[ -n "$manifest" && -f "$manifest" ]]; then
  runfiles_dir=""
elif [[ -d "${self}.runfiles" ]]; then
  runfiles_dir="${self}.runfiles"
  manifest=""
elif [[ -f "${self}.runfiles_manifest" ]]; then
  runfiles_dir=""
  manifest="${self}.runfiles_manifest"
else
  echo "bun_source_binary: unable to locate Bazel runfiles" >&2
  exit 1
fi

manifest_bin_root=""
if [[ -n "$manifest" ]]; then
  manifest_bin_root="$(dirname "$manifest")"
  for ((i = 0; i < {{PACKAGE_DEPTH}}; i++)); do
    manifest_bin_root="$(dirname "$manifest_bin_root")"
  done
fi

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

absolute_manifest_path() {
  local logical="$1" physical="$2" logical_parent
  if [[ "$physical" != /* ]]; then
    logical_parent="$manifest_bin_root/$(dirname "${logical#_main/}")"
    physical="$(cd "$logical_parent" && cd "$(dirname "$physical")" && pwd -P)/$(basename "$physical")"
  fi
  printf '%s\n' "$physical"
}

manifest_lookup() {
  local probe="$1" suffix="" line
  while :; do
    while IFS= read -r line; do
      parse_manifest_line "$line"
      if [[ "$MANIFEST_LOGICAL" == "$probe" ]]; then
        printf '%s%s\n' "$(absolute_manifest_path "$MANIFEST_LOGICAL" "$MANIFEST_PHYSICAL")" "$suffix"
        return 0
      fi
    done < "$manifest"
    [[ "$probe" == */* ]] || return 0
    suffix="/${probe##*/}${suffix}"
    probe="${probe%/*}"
  done
}

rlocation() {
  local path="$1" result
  if [[ -n "$runfiles_dir" ]]; then
    printf '%s\n' "${runfiles_dir}/${path}"
    return 0
  fi
  result="$(manifest_lookup "$path")"
  if [[ -z "$result" ]]; then
    echo "bun_source_binary: missing runfile $path" >&2
    exit 1
  fi
  printf '%s\n' "$result"
}

bun="$(rlocation '{{BUN_PATH}}')"
if [[ -n "$runfiles_dir" ]]; then
  exec "$bun" "$(rlocation '{{ENTRY_POINT}}')" "$@"
fi

materialized_root="$(mktemp -d "${TMPDIR:-/tmp}/bun-runtime-runfiles.XXXXXX")"
trap 'rm -rf "$materialized_root"' EXIT
while IFS= read -r line; do
  parse_manifest_line "$line"
  logical="$MANIFEST_LOGICAL"
  [[ "$logical" == _main/* ]] || continue
  physical="$(absolute_manifest_path "$logical" "$MANIFEST_PHYSICAL")"
  destination="$materialized_root/$logical"
  mkdir -p "$(dirname "$destination")"
  if [[ ! -e "$destination" && ! -L "$destination" ]]; then
    ln -s "$physical" "$destination"
  fi
done < "$manifest"

"$bun" "$materialized_root/{{ENTRY_POINT}}" "$@"
