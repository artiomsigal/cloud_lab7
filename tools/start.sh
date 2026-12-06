#!/bin/bash
LAB=${LAB:-lab}
cd "$(dirname "$0")/.."
tmux has-session -t "$LAB" 2>/dev/null || tmux -f tools/tmux.conf new-session -d -s "$LAB" -n main -x 150 -y 42
pgrep -f "ttyd .*-p 7681" >/dev/null || nohup ttyd -i 127.0.0.1 -p 7681 -W tmux attach -t "$LAB" >/tmp/ttyd-$LAB.log 2>&1 &
sleep 1; curl -s -o /dev/null -w "ttyd http %{http_code}\n" http://127.0.0.1:7681/
