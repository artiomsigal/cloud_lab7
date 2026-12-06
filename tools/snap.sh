#!/bin/bash
d="$(cd "$(dirname "$0")/.." && pwd)/docs/screenshots"; mkdir -p "$d"
node "$(dirname "$0")/shot.mjs" "$d/$1.png" && echo "saved $d/$1.png"
