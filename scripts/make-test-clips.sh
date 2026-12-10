#!/bin/bash
# Makes the short test clips scripts/run-matrix.py converts: aac.mov, pcm.mov, silent.mov and hdr.mov.
#   scripts/make-test-clips.sh OUT_DIR
set -euo pipefail
out="${1:?usage: make-test-clips.sh OUT_DIR}"
mkdir -p "$out"
meta=(-metadata creation_time=2024-05-01T10:00:00Z -metadata location=+37.7749-122.4194/)
video=(-f lavfi -i "testsrc2=size=601x401:rate=60:duration=6")
tone=(-f lavfi -i "sine=frequency=440:duration=6")
q=(-hide_banner -loglevel error -y)

ffmpeg "${q[@]}" "${video[@]}" "${tone[@]}" -c:v libx264 -pix_fmt yuv444p -c:a aac "${meta[@]}" -shortest "$out/aac.mov"
ffmpeg "${q[@]}" "${video[@]}" "${tone[@]}" -c:v libx264 -pix_fmt yuv444p -c:a pcm_s16le "${meta[@]}" -shortest "$out/pcm.mov"
ffmpeg "${q[@]}" "${video[@]}" -c:v libx264 -pix_fmt yuv444p "${meta[@]}" "$out/silent.mov"
ffmpeg "${q[@]}" -f lavfi -i "testsrc2=size=640x360:rate=30:duration=4" \
  -c:v libx265 -pix_fmt yuv420p10le -tag:v hvc1 -x265-params log-level=error "$out/hdr.mov"
echo "wrote test clips to $out"
