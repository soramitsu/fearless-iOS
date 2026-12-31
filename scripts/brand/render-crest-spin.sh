#!/bin/bash
# Renders the first screen's turning glass crest from the committed master crest and encodes it for the app:
#   fearless/Brand/crest-spin.mov        two turns, 3.8 s, 840 px, 60 fps, HEVC with alpha, no audio track
#   fearless/Brand/crest-spin-still.png  the first frame, for Reduce Motion and until the loop shows
# Usage: scripts/brand/render-crest-spin.sh [frames directory]
# Existing frames are kept, so an interrupted render continues. Needs Blender 5.3 (BLENDER) and ffmpeg on a Mac.
# A GPU render is not bit-exact: after a new one, look at it, then update the two hashes in generate-ios-brand-assets.mjs
# and run that script.
set -euo pipefail
root=$(cd "$(dirname "$0")/../.." && pwd)
blender=${BLENDER:-/Applications/Blender.app/Contents/MacOS/Blender}
frames=${1:-$root/build/crest-spin}
turns=2
size=840
fps=60
crest=$root/fearless/Assets.xcassets/logo.imageset/logo.svg

mkdir -p "$frames"
"$blender" -b --python-exit-code 1 -P "$root/scripts/brand/render-crest-spin.py" -- "$crest" "$frames" \
  --size 900 --fps "$fps" --samples 96

# Apple reads HEVC alpha as premultiplied; Blender writes straight alpha.
ffmpeg -v error -y -stream_loop $((turns - 1)) -framerate "$fps" -start_number 0 -i "$frames/%04d.png" \
  -vf "scale=$size:$size:flags=lanczos,format=gbrap,premultiply=inplace=1,format=bgra,setparams=color_primaries=bt709:color_trc=bt709:colorspace=bt709" \
  -an -c:v hevc_videotoolbox -allow_sw 1 -alpha_quality 0.8 -b:v 2500k -g $((fps * 19 / 10)) -tag:v hvc1 \
  -map_metadata -1 -movflags +faststart "$root/fearless/Brand/crest-spin.mov"
ffmpeg -v error -y -i "$frames/0000.png" -vf "scale=$size:$size:flags=lanczos" "$root/fearless/Brand/crest-spin-still.png"
shasum -a 256 "$root/fearless/Brand/crest-spin.mov" "$root/fearless/Brand/crest-spin-still.png"
