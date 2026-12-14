#!/bin/bash

# Makes photos as large as the apps send them, with ImageMagick:
#   image-N.jpg   at most 1,600 pixels a side and 255 KB; noise keeps JPEG from compressing them much, as camera photos
#   image-N.txt   its preview, a JPEG data URI of at most 14,000 characters, as ComposeView.kt makes it
# Usage: scripts/ci/desktop-memory/media.sh <dir> <count>

set -euo pipefail

dir=$1
count=$2
mkdir -p "$dir"
font=$(fc-match -f '%{file}' 'DejaVu Sans:bold')
colours=("rgb(235,80,70)" "rgb(80,200,90)" "rgb(70,130,240)" "rgb(240,170,40)" "rgb(160,90,220)" "rgb(40,180,190)" "rgb(220,90,150)" "rgb(120,120,120)")

for i in $(seq 1 "$count"); do
  c=${colours[$((i % ${#colours[@]}))]}
  if [ $((i % 3)) -eq 0 ]; then geometry=1200x1600; else geometry=1600x1200; fi
  convert -size "$geometry" gradient:"$c-white" -seed "$i" -attenuate 0.6 +noise Gaussian \
    -font "$font" -pointsize 200 -fill black -gravity center -annotate +0+0 "photo $i" "$dir/source.png"
  quality=85
  scale=100
  while :; do
    convert "$dir/source.png" -resize "$scale%" -quality "$quality" "$dir/image-$i.jpg"
    [ "$(stat -c %s "$dir/image-$i.jpg")" -gt 261120 ] || break
    if [ "$quality" -gt 60 ]; then
      quality=$((quality - 5))
    else
      scale=$((scale * 85 / 100))
    fi
  done
  size=400
  while :; do
    convert "$dir/image-$i.jpg" -resize "${size}x${size}" -quality 80 "$dir/preview.jpg"
    uri="data:image/jpg;base64,$(base64 -w 0 "$dir/preview.jpg")"
    [ "${#uri}" -gt 14000 ] || break
    size=$((size * 9 / 10))
  done
  echo "$uri" > "$dir/image-$i.txt"
  echo "image-$i.jpg: $(identify -format '%wx%h' "$dir/image-$i.jpg"), quality $quality, $(stat -c %s "$dir/image-$i.jpg") bytes, preview ${#uri} characters"
done
rm -f "$dir/source.png" "$dir/preview.jpg"
