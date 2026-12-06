#!/bin/bash
d="$(cd "$(dirname "$0")/.." && pwd)/docs/screenshots"; mkdir -p "$d"
f=$(ls -t "$HOME"/.t3/userdata/browser-artifacts/*.png | head -1)
cp "$f" "$d/$1.png" && echo "kept $1 <- $(basename "$f")"
