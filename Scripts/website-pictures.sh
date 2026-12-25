#!/bin/bash
# Cuts the pictures of the site out of the snapshot references, light and dark.
# The references are current by definition: CI compares them with the app.
# Run it after a recording that changes one of these screens, then look at each picture.
set -euo pipefail
cd "$(dirname "$0")/.."
FROM=Apps/ReachyUISnapshotTests/__Snapshots__
OUT=docs/media/app
mkdir -p "$OUT"

# name, reference, then the cut in pixels of the reference: top, height.
# A cut leaves out the parts that a capture draws wrong: toolbar buttons and bottom bars.
cut() {
  local name=$1 reference=$2 top=$3 height=$4 scheme file
  for scheme in "" -dark; do
    file="$FROM/$reference-iPhone-16-Pro$scheme.1.png"
    if head -c 40 "$file" | grep -q git-lfs; then git lfs pull -I "$file" -X ""; fi
    # sips centres a cut that starts at 0, so the offset is never 0.
    sips -c "$height" 780 --cropOffset "$top" 1 "$file" --out "$OUT/$name$scheme.png" >/dev/null
  done
}

cut drive   ControllerScreenPreviewsTests.generated/Controller-following-a-head 250 1200
cut talk    ConversationPreviewsTests.generated/Conversation-listening 125 640
cut feel    EmotionWheelPreviewsTests.generated/Emotions-wheel 240 690
cut persona PersonaPreviewsTests.generated/Personalities-generated-avatar 250 1040
cut apps    AppStorePreviewsTests.generated/Apps-discover 230 1060
cut state   RobotHealthPreviewsTests.generated/State-both-halves 240 1430

mkdir -p docs/media/stickers
for name in astronaut cooking-chief captain hacker cowboy student; do
  sips --resampleWidth 256 "art/stickers/$name.png" --out "docs/media/stickers/$name.png" >/dev/null
done
# These have no still. sips takes the first frame of the animation, and that frame is the gesture.
for name in hello thanks hooray hug santa-hat fir-tree; do
  sips --resampleWidth 256 "Apps/ReachyStickers/Resources/Stickers.xcassets/ReachyMini.stickerpack/$name.sticker/$name.png" \
    --out "docs/media/stickers/$name.png" >/dev/null
done
