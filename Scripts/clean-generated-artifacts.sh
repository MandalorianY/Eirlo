#!/bin/zsh

set -euo pipefail

script_directory="${0:A:h}"
project_root="${script_directory:h}"

find "${project_root}" -maxdepth 1 -type d \
  \( -name '.derived' -o -name '.derived-*' -o -name '.test-results' \) -print0 |
  while IFS= read -r -d '' target; do
    target_name="${target:t}"
    case "${target_name}" in
      .derived|.derived-*|.test-results)
        if /usr/bin/pgrep -f "${target}/Build/Products/" >/dev/null 2>&1; then
          print -u2 "Skipping active build directory: ${target}"
          continue
        fi
        rm -rf -- "${target}"
        ;;
      *)
        print -u2 "Refusing to remove unexpected path: ${target}"
        exit 1
        ;;
    esac
  done
