#!/bin/sh
# Makes a test music folder of empty files named like songs on the stand-in site's example gig.
# Booth Buddy reads the names only. Nothing here touches Serato, rekordbox or your real music.
set -e
DIR="$HOME/Desktop/Booth Buddy test music"
mkdir -p "$DIR"
for name in \
  "The Killers - Mr. Brightside (Clean).mp3" \
  "Earth, Wind & Fire - September (Intro).mp3" \
  "Usher feat. Lil Jon & Ludacris - Yeah! (Clean).mp3" \
  "Mark Ronson ft. Bruno Mars - Uptown Funk (Clean).mp3" \
  "DJ Casper - Cha Cha Slide.mp3" \
  "Beyonce - Crazy In Love (Clean).mp3" \
  "Elvis Presley - Can't Help Falling in Love.mp3" \
  "Los Del Rio - Macarena.mp3"; do
  : > "$DIR/$name"
done
echo "Made $DIR with 8 empty song files."
