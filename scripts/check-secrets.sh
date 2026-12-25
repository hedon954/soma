#!/usr/bin/env bash

set -euo pipefail

root_dir="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
cd "$root_dir"

patterns=(
  'sk-[A-Za-z0-9_-]{20,}'
  'ghp_[A-Za-z0-9]{20,}'
  'github_pat_[A-Za-z0-9_]{20,}'
  'AKIA[A-Z0-9]{16}'
  '-----BEGIN [A-Z ]*PRIVATE KEY-----'
)

files=()
while IFS= read -r -d '' file_path; do
  [[ -f "$file_path" ]] || continue
  case "$file_path" in
    *.jpg | *.jpeg | *.png | *.gif | *.pdf | *.xcassets/*) continue ;;
  esac
  files+=("$file_path")
done < <(git ls-files --cached --others --exclude-standard -z)

failed=0
chunk_size=200

scan_chunk() {
  local pattern="$1"
  shift
  local matched_file
  while IFS= read -r matched_file; do
    [[ -n "$matched_file" ]] || continue
    echo "Potential secret in $matched_file matching: $pattern" >&2
    failed=1
  done < <(LC_ALL=C grep -I -lE -- "$pattern" "$@" || true)
}

if [[ "${#files[@]}" -gt 0 ]]; then
  for pattern in "${patterns[@]}"; do
    chunk=()
    for file_path in "${files[@]}"; do
      chunk+=("$file_path")
      if [[ "${#chunk[@]}" -ge "$chunk_size" ]]; then
        scan_chunk "$pattern" "${chunk[@]}"
        chunk=()
      fi
    done
    if [[ "${#chunk[@]}" -gt 0 ]]; then
      scan_chunk "$pattern" "${chunk[@]}"
    fi
  done
fi

if [[ "$failed" -ne 0 ]]; then
  echo "Secret check failed. Remove the credential before committing." >&2
  exit 1
fi

echo "Secret patterns passed."
