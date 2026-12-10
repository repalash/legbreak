#!/bin/bash
# Stand-in for ffmpeg in tests: logs its arguments, prints -progress output like the real thing,
# then copies the input to the output. FAKE_MODE=fail makes it fail, FAKE_MODE=slow makes it slow.
LOG="${FAKE_LOG:-/tmp/fake-ffmpeg.log}"
in=""; prev=""
for a in "$@"; do [ "$prev" = "-i" ] && in="$a"; prev="$a"; done
out="${@: -1}"
echo "START $(date +%s.%N 2>/dev/null || date +%s) $*" >> "$LOG"

if [ "$FAKE_MODE" = fail ]; then
  echo "Error opening input: Invalid data found when processing input" >&2
  echo "END fail" >> "$LOG"
  exit 1
fi

step=0.15; [ "$FAKE_MODE" = slow ] && step=0.6
for us in 500000 1000000 1500000 2000000 2500000 3000000; do
  printf 'frame=10\nout_time_us=%s\nout_time_ms=%s\nprogress=continue\n' "$us" "$us"
  sleep "$step"
done
printf 'progress=end\n'
cp "$in" "$out"
echo "END ok $out" >> "$LOG"
exit 0
