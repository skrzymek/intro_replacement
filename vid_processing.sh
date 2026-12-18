#!/usr/bin/env bash
set -e

usage() {
  echo "Usage: $0 -n <intro.mp4> -i <video.mp4>"
  echo "  -n    Path to the intro video file"
  echo "  -i    Path to the main 2-hour video file"
  exit 1
}

INTRO_VIDEO=""
INPUT_VIDEO=""

while getopts ":n:i:h" opt; do
  case "$opt" in
    n) INTRO_VIDEO="$OPTARG" ;;
    i) INPUT_VIDEO="$OPTARG" ;;
    h) usage ;;
    \?) echo "Invalid flag: -$OPTARG" >&2; usage ;;
    :) echo "Flag -$OPTARG requires a file path." >&2; usage ;;
  esac
done

# Verify both flags were provided and files exist
if [[ -z "$INTRO_VIDEO" || -z "$INPUT_VIDEO" ]]; then
  echo "Error: Both -n (intro) and -i (main video) flags are required." >&2
  usage
fi

if [[ ! -f "$INTRO_VIDEO" ]]; then
  echo "Error: Intro file '$INTRO_VIDEO' not found." >&2
  exit 1
fi

if [[ ! -f "$INPUT_VIDEO" ]]; then
  echo "Error: Main video file '$INPUT_VIDEO' not found." >&2
  exit 1
fi

TRIMMED_VIDEO="trimmed.mp4"
INTRO_FIXED="intro_fixed.mp4"
CONCAT_LIST="list.txt"
JOINED_VIDEO="joined.mp4"
REENCODED="reencoded.mp4"
OUTPUT_VIDEO="final.mp4"

# Verify required files exist
if [[ ! -f "$INPUT_VIDEO" || ! -f "$INTRO_VIDEO" ]]; then
  echo "Error: Make sure both '$INPUT_VIDEO' and '$INTRO_VIDEO' are in this folder."
  exit 1
fi

# 0. Ask for trim timestamp (##:##:##)
while true; do
  read -rp "Enter trim start timestamp (HH:MM:SS, e.g., 00:03:15): " TRIM_TIME
  if [[ "$TRIM_TIME" =~ ^[0-9]{2}:[0-9]{2}:[0-9]{2}$ ]]; then
    break
  else
    echo "Invalid format. Please use exact format ##:##:## (e.g., 00:03:15)."
  fi
done

echo ""
echo "1/5 Left-trimming $INPUT_VIDEO starting at $TRIM_TIME (resetting timestamps)..."
ffmpeg -y -ss "$TRIM_TIME" -i "$INPUT_VIDEO" -c copy -avoid_negative_ts make_zero "$TRIMMED_VIDEO"

echo ""
echo "2/5 Inspecting $TRIMMED_VIDEO specs with ffprobe..."
WIDTH=$(ffprobe -v error -select_streams v:0 -show_entries stream=width -of default=noprint_wrappers=1:nokey=1 "$TRIMMED_VIDEO")
HEIGHT=$(ffprobe -v error -select_streams v:0 -show_entries stream=height -of default=noprint_wrappers=1:nokey=1 "$TRIMMED_VIDEO")
FPS_RAW=$(ffprobe -v error -select_streams v:0 -show_entries stream=r_frame_rate -of default=noprint_wrappers=1:nokey=1 "$TRIMMED_VIDEO")
TIME_BASE=$(ffprobe -v error -select_streams v:0 -show_entries stream=time_base -of default=noprint_wrappers=1:nokey=1 "$TRIMMED_VIDEO")
TIMESCALE="${TIME_BASE#*/}"
SAMPLE_RATE=$(ffprobe -v error -select_streams a:0 -show_entries stream=sample_rate -of default=noprint_wrappers=1:nokey=1 "$TRIMMED_VIDEO")

# Fallback if audio sample rate is missing
if [[ -z "$SAMPLE_RATE" ]]; then
  SAMPLE_RATE="44100"
fi

echo "Detected specs -> ${WIDTH}x${HEIGHT} | fps: ${FPS_RAW} | timescale: ${TIMESCALE} | audio: ${SAMPLE_RATE} Hz"

echo ""
echo "3/5 Adjusting $INTRO_VIDEO to match $TRIMMED_VIDEO (locking A/V lengths)..."
ffmpeg -y -i "$INTRO_VIDEO" \
  -vf "scale=${WIDTH}:${HEIGHT}:force_original_aspect_ratio=decrease,pad=${WIDTH}:${HEIGHT}:(ow-iw)/2:(oh-ih)/2,fps=${FPS_RAW},format=yuv420p" \
  -c:v libx264 -video_track_timescale "$TIMESCALE" \
  -colorspace bt709 -color_primaries bt709 -color_trc bt709 -color_range tv \
  -af "aresample=async=1:first_pts=0" \
  -c:a aac -ar "$SAMPLE_RATE" -ac 2 \
  -shortest \
  "$INTRO_FIXED"

echo ""
echo "4/5 Concatenating $INTRO_FIXED and $TRIMMED_VIDEO..."
printf "file '%s'\nfile '%s'\n" "$INTRO_FIXED" "$TRIMMED_VIDEO" > "$CONCAT_LIST"
ffmpeg -y -f concat -safe 0 -i "$CONCAT_LIST" -c copy "$JOINED_VIDEO"

echo ""
echo "5/5 Re-encoding final video for Spotify (resyncing audio across the join)..."
ffmpeg -y -i "$JOINED_VIDEO" \
  -vf "scale=${WIDTH}:${HEIGHT},fps=${FPS_RAW},format=yuv420p" \
  -c:v libx264 -preset veryfast -crf 21 \
  -profile:v high -level 4.0 \
  -colorspace bt709 -color_primaries bt709 -color_trc bt709 -color_range tv \
  -af "aresample=async=1" \
  -c:a aac -b:a 192k -ar "$SAMPLE_RATE" -ac 2 \
  -movflags +faststart \
  "$REENCODED"

ffmpeg -y -i "$REENCODED" -c copy -shortest "$OUTPUT_VIDEO"

echo ""
echo "Done! Your Spotify-ready video is saved as: $OUTPUT_VIDEO"
rm -f "$TRIMMED_VIDEO" "$INTRO_FIXED" "$CONCAT_LIST" "$JOINED_VIDEO" "$REENCODED"
echo "Cleanup complete."