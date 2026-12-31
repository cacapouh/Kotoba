#!/bin/bash
set -eu
cd "$(dirname "$0")"
base=https://huggingface.co/third-intelligence/Haas-ja-v1.5-CoreML/resolve/d94a9ea278fe0b23d2e4fcc3c4d5e11d547ee061/Haas-ja-v1.5-int8
while read -r size hash path; do
 file=".model/$path"
 mkdir -p "$(dirname "$file")"
 if [[ ! -f "$file" ]] || [[ $(stat -f%z "$file") != "$size" ]]; then
   echo "$path"
   curl -fLsS --retry 3 "$base/$path" -o "$file.tmp"
   test "$(stat -f%z "$file.tmp")" = "$size"
   mv "$file.tmp" "$file"
 fi
 if [[ "$hash" != - ]]; then echo "$hash  $file" | shasum -a 256 -c -; fi
done < Model.list
