#!/bin/bash
# usage: tx.sh "<command>" [timeout_sec=90] [tail_lines=15]
T="${LAB:-lab}:main"
cmd="$1"
if [[ "$cmd" == *";" ]]; then tmux send-keys -t "$T" -l "${cmd%;}"; tmux send-keys -t "$T" -l '\;'; else tmux send-keys -t "$T" -l "$cmd"; fi
tmux send-keys -t "$T" Enter
sleep 1
t=${2:-90}
prompt_re='([%$#>]|[Pp]assword[^:]*:)[[:space:]]*$'
for _ in $(seq 1 $((t*4))); do
  last=$(tmux capture-pane -p -t "$T" | grep -v '^[[:space:]]*$' | tail -1)
  [[ "$last" =~ $prompt_re ]] && { tmux capture-pane -p -t "$T" | grep -v '^[[:space:]]*$' | tail -n "${3:-15}"; exit 0; }
  sleep 0.25
done
echo TIMEOUT; tmux capture-pane -p -t "$T" | tail -5
