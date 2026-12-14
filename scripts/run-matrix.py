#!/usr/bin/env python3
"""Runs every FFmpeg command from `swift run legbreak-matrix` against real clips and checks the results.
Usage: run-matrix.py matrix.tsv IN_DIR OUT_DIR"""
import json, subprocess, sys, os

tsv, in_dir, out_dir = sys.argv[1:4]
os.makedirs(out_dir, exist_ok=True)

def probe(path):
    r = subprocess.run(["ffprobe", "-v", "error", "-print_format", "json", "-show_streams", "-show_format", path],
                       capture_output=True, text=True)
    return json.loads(r.stdout or "{}")

ok = bad = 0
for line in open(tsv):
    if not line.startswith("CASE\t"):
        continue
    _, name, src, expected, args_json = line.rstrip("\n").split("\t")
    args = json.loads(args_json)
    safe = "".join(c if c.isalnum() else "_" for c in name)
    out = args[-1].replace("/OUT/out", f"{out_dir}/{safe}")
    args = [a.replace(f"/IN/{src}.mov", f"{in_dir}/{src}.mov") for a in args[:-1]] + [out]
    # Hardware encoders only exist on a Mac: check arguments only
    if any("videotoolbox" in a for a in args):
        print(f"SKIP  {name:34} (Mac hardware encoder; arguments only)")
        continue
    r = subprocess.run(["ffmpeg"] + args, capture_output=True, text=True)
    progress_seen = "out_time_us=" in r.stdout and "progress=end" in r.stdout
    problems = []
    if r.returncode != 0:
        problems.append("ffmpeg failed: " + r.stderr.strip()[-300:])
    else:
        info = probe(out)
        streams = info.get("streams", [])
        v = next((s for s in streams if s["codec_type"] == "video"), None)
        audio = [s for s in streams if s["codec_type"] == "audio"]
        dur = float(info.get("format", {}).get("duration", 0))
        if expected != "-" and abs(dur - float(expected)) > 0.15:
            problems.append(f"duration {dur:.2f}s, expected {expected}")
        if not progress_seen:
            problems.append("no progress output")
        tags = info.get("format", {}).get("tags", {})
        detail = f"{v['codec_name']} {v['width']}x{v['height']} {v.get('pix_fmt')} {v.get('avg_frame_rate')} | " \
                 f"audio={','.join(a['codec_name'] for a in audio) or 'none'} | {dur:.2f}s | {os.path.getsize(out)//1024}KB"
        if "creation_time" in tags or "location" in tags:
            detail += " | has date/location"
        # Per-case expectations
        n = name.lower()
        fr = v.get("avg_frame_rate", "0/1").split("/")
        fps = float(fr[0]) / float(fr[1] or 1) if fr[1] != "0" else 0
        if "speed" in n and "0.5" not in n and fps > 61:
            problems.append(f"frame rate multiplied to {fps:.0f} fps")
        if "no audio" in n or "noaudio" in n or "gif" in n or "silent" in n or "10bit" in n:
            if audio: problems.append("audio should be gone")
        elif not audio:
            problems.append("audio missing")
        if "strip" in name and ("creation_time" in tags or "location" in tags):
            problems.append("metadata not stripped")
        if name == "default" and "creation_time" not in tags:
            problems.append("metadata should be kept")
        if "scale360" in name and v["height"] != 360: problems.append("height not 360")
        if "crop-half" in name and (v["width"], v["height"]) != (300, 200):
            problems.append(f"cropped to {v['width']}x{v['height']}, expected 300x200")
        if "noupscale" in name and v["height"] > 401: problems.append("upscaled")
        if "fps30" in name and v["avg_frame_rate"] != "30/1": problems.append("fps not 30")
        if name == "default" and (v["width"] % 2 or v["height"] % 2): problems.append("odd size")
        if "10bit" in name and v.get("pix_fmt") != "yuv420p10le": problems.append("lost 10-bit")
        if "extra-args" in name and tags.get("title") != "My clip": problems.append("extra args not applied")
        if "pcm-to-mp4" in name and audio and audio[0]["codec_name"] != "aac": problems.append("pcm should become aac in mp4")
    if problems:
        bad += 1
        print(f"FAIL  {name:34} " + "; ".join(problems))
    else:
        ok += 1
        print(f"OK    {name:34} {detail}")
print(f"\n{ok} passed, {bad} failed")
