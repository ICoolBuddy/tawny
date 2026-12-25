#!/usr/bin/env bash
# Makes the test clips: a moving pattern with a frame clock and four rising notes.
# The MP4s with VP9 and AV1 are the WebM streams moved over unchanged, and the Opus sound is always the one from the WebM.
# Usage: make-clips.sh <output folder>
set -euo pipefail
out=$1; mkdir -p "$out"; t=$(mktemp -d); trap 'rm -r "$t"' EXIT
ff() { ffmpeg -hide_banner -loglevel error -nostdin -y "$@"; }
picture() { echo "testsrc2=size=$1:rate=$2:duration=$3,noise=alls=10:allf=t,format=yuv420p"; }
sound() { echo "aevalsrc='0.2*sin(2*PI*t*(330+110*floor(mod(t,4))))|0.2*sin(2*PI*t*(220+110*floor(mod(t,4))))':s=48000:d=$1"; }

ff -f lavfi -i "$(sound 4)" -c:a libopus -b:a 160k "$t/4.webm"
ff -f lavfi -i "$(sound 60)" -c:a libopus -b:a 160k "$t/60.webm"

h264() { # name size fps rate seconds
  ff -f lavfi -i "$(picture "$2" "$3" "$5")" -i "$t/$5.webm" -c:v libx264 -preset veryfast -profile:v high -b:v "$4" -maxrate "$4" -bufsize "$4" \
    -c:a copy -movflags +faststart "$out/$1.mp4"; }
hevc() {
  ff -f lavfi -i "$(picture "$2" "$3" 4)" -i "$t/4.webm" -c:v libx265 -preset veryfast -x265-params log-level=error -b:v "$4" -maxrate "$4" -bufsize "$4" \
    -tag:v hvc1 -c:a copy -movflags +faststart "$out/$1.mp4"; }

h264 h264-1080p30-opus 1920x1080 30 3M 4 &
h264 h264-1080p60-opus 1920x1080 60 6M 4 &
h264 h264-1440p30-opus 2560x1440 30 6M 4 &
h264 long-h264-opus 640x360 30 300k 60 &
wait
hevc hevc-1080p60-opus 1920x1080 60 5M &
hevc hevc-1440p30-opus 2560x1440 30 6M &
hevc hevc-2160p30-opus 3840x2160 30 10M &
wait
ff -i "$out/h264-1080p30-opus.mp4" -c:v copy -c:a aac -b:a 128k -movflags +faststart "$out/h264-1080p30-aac.mp4"
ff -f lavfi -i "$(picture 1920x1080 30 4)" -i "$t/4.webm" -c:v libvpx-vp9 -deadline realtime -cpu-used 6 -row-mt 1 -b:v 3M -c:a copy "$out/vp9-1080p30-opus-webm.webm" &
ff -f lavfi -i "$(picture 1920x1080 30 4)" -i "$t/4.webm" -c:v libsvtav1 -preset 10 -b:v 3M -c:a copy "$t/av1.webm" &
wait
ff -i "$out/vp9-1080p30-opus-webm.webm" -c copy -movflags +faststart "$out/vp9-1080p30-opus.mp4"
ff -i "$t/av1.webm" -c copy -movflags +faststart "$out/av1-1080p30-opus.mp4"
