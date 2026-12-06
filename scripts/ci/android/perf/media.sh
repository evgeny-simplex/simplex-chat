#!/bin/bash

# Makes the media of the seeded chats with ImageMagick and FFmpeg, as large as the apps make them:
#   avatars/NN.txt              profile images, JPEG data URIs of at most 12,500 characters (maxProfileImageSize)
#   files/image-NN.jpg          photos of at most 1,600 pixels a side and 255 KB, with previews image-NN.txt,
#                               JPEG data URIs of at most 14,000 characters, as ComposeView.kt makes them
#   files/voice-NN.m4a          AAC voice messages of 3 to 40 s; voice.txt lists "name seconds"
# Noise keeps JPEG from compressing the pictures much, as it does camera photos.
# Usage: scripts/ci/android/perf/media.sh <dir>

set -euo pipefail

dir=$1
mkdir -p "$dir/avatars" "$dir/files"
font=$(fc-match -f '%{file}' 'DejaVu Sans:bold')
colours=("rgb(235,80,70)" "rgb(80,200,90)" "rgb(70,130,240)" "rgb(240,170,40)" "rgb(160,90,220)" "rgb(40,180,190)" "rgb(220,90,150)" "rgb(120,120,120)")

# JPEG data URI of the picture, scaled down until it is at most the given number of characters
data_uri() {
  local source=$1 max=$2 size=$3 file uri
  file=$(mktemp --suffix .jpg)
  while :; do
    convert "$source" -resize "${size}x${size}" -quality 80 "$file"
    uri="data:image/jpg;base64,$(base64 -w 0 "$file")"
    [ "${#uri}" -gt "$max" ] || break
    size=$((size * 9 / 10))
  done
  rm "$file"
  echo "$uri"
}

for i in $(seq -w 1 48); do
  c=${colours[$((10#$i % ${#colours[@]}))]}
  letter=$(printf "\\x$(printf %x $((65 + 10#$i % 26)))")
  convert -size 256x256 gradient:"$c-black" -seed "$i" -attenuate 0.4 +noise Gaussian \
    -font "$font" -pointsize 150 -fill white -gravity center -annotate +0+0 "$letter" "$dir/avatar-source.png"
  data_uri "$dir/avatar-source.png" 12500 256 > "$dir/avatars/$i.txt"
done
rm "$dir/avatar-source.png"

for i in $(seq -w 1 24); do
  c=${colours[$((10#$i % ${#colours[@]}))]}
  if [ $((10#$i % 3)) -eq 0 ]; then geometry=1200x1600; else geometry=1600x1200; fi
  convert -size "$geometry" gradient:"$c-white" -seed "$i" -attenuate 0.6 +noise Gaussian \
    -font "$font" -pointsize 200 -fill black -gravity center -annotate +0+0 "photo $i" "$dir/source.png"
  quality=85
  scale=100
  while :; do
    convert "$dir/source.png" -resize "$scale%" -quality "$quality" "$dir/files/image-$i.jpg"
    [ "$(stat -c %s "$dir/files/image-$i.jpg")" -gt 261120 ] || break
    if [ "$quality" -gt 60 ]; then
      quality=$((quality - 5))
    else
      scale=$((scale * 85 / 100))
    fi
  done
  echo "image-$i.jpg: $(identify -format '%wx%h' "$dir/files/image-$i.jpg"), quality $quality, $(stat -c %s "$dir/files/image-$i.jpg") bytes"
  data_uri "$dir/files/image-$i.jpg" 14000 400 > "$dir/files/image-$i.txt"
done
rm "$dir/source.png"

: > "$dir/files/voice.txt"
for i in $(seq -w 1 12); do
  secs=$((3 + (10#$i * 7) % 38))
  ffmpeg -loglevel error -f lavfi -i "sine=frequency=$((200 + 10#$i * 40)):duration=$secs" -c:a aac -b:a 32k -ac 1 -ar 16000 "$dir/files/voice-$i.m4a"
  echo "voice-$i.m4a $secs" >> "$dir/files/voice.txt"
done

du -sh "$dir/avatars" "$dir/files"
ls -la "$dir/files" | head -n 20
