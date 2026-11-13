#!/bin/bash
# Runs every WallSpike strategy on 1 display and on all displays, and records
# in-process metrics (CPU, footprint) plus system-side ones (decoder pipelines,
# WindowServer CPU, GPU utilisation) for each run.
#
#   ./bench.sh /path/to/video.mp4            # default 25 s per run
#   DUR=40 ./bench.sh /path/to/video.mp4
set -uo pipefail

cd "$(dirname "$0")"
FILE=${1:?usage: bench.sh video.mp4}
DUR=${DUR:-25}
WARM=${WARM:-5}
BIN=.build/release/WallSpike
OUT=results/$(date +%Y%m%d-%H%M%S)
mkdir -p "$OUT"

swift build -c release >/dev/null || exit 1
WS_PID=$(pgrep -x WindowServer)

gpu_util() { ioreg -r -d 1 -w 0 -c IOAccelerator | grep -oE '"Device Utilization %"=[0-9]+' | head -1 | cut -d= -f2; }

run() {
  local name=$1; shift
  echo "▶ $name" >&2
  "$BIN" --file "$FILE" --warmup "$WARM" --duration "$DUR" "$@" >"$OUT/$name.out" 2>"$OUT/$name.log" &
  local pid=$!
  sleep $((WARM + 2))

  # System-side measurements while the run is in its measurement window.
  local gsum=0 gn=0
  top -l 3 -s 4 -pid "$WS_PID" -stats cpu 2>/dev/null | tail -1 >"$OUT/$name.ws" &
  local toppid=$!
  sample "$pid" 2 -file "$OUT/$name.sample" >/dev/null 2>&1
  for _ in $(seq 1 8); do g=$(gpu_util); gsum=$((gsum + ${g:-0})); gn=$((gn + 1)); sleep 1; done
  wait $toppid
  wait "$pid"

  local mentor converter
  mentor=$(grep -E '^\s+[0-9]+ Thread_' "$OUT/$name.sample" 2>/dev/null | grep -c videomentor)
  converter=$(grep -E '^\s+[0-9]+ Thread_' "$OUT/$name.sample" 2>/dev/null | grep -c videomediaconverter)
  printf '%s ws_cpu=%s gpu_util=%s mentor_threads=%s converter_threads=%s\n' \
    "$(grep RESULT "$OUT/$name.out" | sed 's/^RESULT //')" \
    "$(tr -d ' ' <"$OUT/$name.ws")" "$((gsum / gn))" "$mentor" "$converter" | tee -a "$OUT/summary.txt"
  sleep 2
}

run baseline-none        --mode none
run perscreen-1          --mode perscreen --screens 1
run perscreen-all        --mode perscreen --screens all
run shared-1             --mode shared    --screens 1
run shared-all           --mode shared    --screens all
run fanout420f-1         --mode fanout    --screens 1 --format 420f
run fanout420f-all       --mode fanout    --screens all --format 420f
run fanoutbgra-all       --mode fanout    --screens all --format bgra

echo
echo "Results: $OUT/summary.txt"
