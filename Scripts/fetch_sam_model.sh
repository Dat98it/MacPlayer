#!/bin/bash
# Fetches Segment Anything 2.1 Small (Meta; Core ML by Apple, Apache-2.0) into Resources/Models/SAM2 when it is not there, from
# a pinned revision, and checks every file's SHA-256. Its weights (94 MB) are over GitHub's file limit, so they are not in the
# repository. The installed app never downloads anything: the model is built into it.
set -euo pipefail
cd "$(dirname "$0")/.."
DEST=Resources/Models/SAM2
REV=883f5787eb0be35ce6965907a8bc1f5320a5a02e
BASE="https://huggingface.co/apple/coreml-sam2.1-small/resolve/$REV"
FILES=("SAM2_1SmallImageEncoderFLOAT16.mlpackage/Manifest.json:442f9102d1a37c2699fce89b1f5257d35ebd0a7096f1773501cb0aba94fe95b6"
       "SAM2_1SmallImageEncoderFLOAT16.mlpackage/Data/com.apple.CoreML/model.mlmodel:736602a3130875072f843df123ce3ceff41ec2f917a867da56f7c2264d81a567"
       "SAM2_1SmallImageEncoderFLOAT16.mlpackage/Data/com.apple.CoreML/weights/weight.bin:6128a58f10cbcb7797bd12a7ec1e05ab4e9f8c80bd14ed05bbc43a9c9935a9c3"
       "SAM2_1SmallPromptEncoderFLOAT16.mlpackage/Manifest.json:b368a8e831599464347890a79c054df143c163d9928e3e0a2ab6ef7c00a425d4"
       "SAM2_1SmallPromptEncoderFLOAT16.mlpackage/Data/com.apple.CoreML/model.mlmodel:3a83c167d8bd63e80f86349a78c2ab0527ce97eca1f848a4ce57fe5351241fa3"
       "SAM2_1SmallPromptEncoderFLOAT16.mlpackage/Data/com.apple.CoreML/weights/weight.bin:e29c6c65ef7754f8f6ed26155ca39ea703de3a7f576be5a7d3b8e29545059f31"
       "SAM2_1SmallMaskDecoderFLOAT16.mlpackage/Manifest.json:d95d732931f590dbf6a08ea1fe58a6659ced8971c5b2a671d79091be1a63b9e1"
       "SAM2_1SmallMaskDecoderFLOAT16.mlpackage/Data/com.apple.CoreML/model.mlmodel:3536b71674dc706381f42833b55627fd3d1f2c1b68a365b49255284b4f7b55c7"
       "SAM2_1SmallMaskDecoderFLOAT16.mlpackage/Data/com.apple.CoreML/weights/weight.bin:dbc4910c434fee657ed9f001da7abcb467d2a37ac235099c6aa47628b122ec4e")
ok=1
for entry in "${FILES[@]}"; do
  f="${entry%%:*}"; sum="${entry##*:}"
  if [[ ! -f "$DEST/$f" ]] || [[ "$(shasum -a 256 "$DEST/$f" | cut -d' ' -f1)" != "$sum" ]]; then ok=0; fi
done
if [[ $ok == 1 ]]; then echo "SAM 2.1 model present and verified."; exit 0; fi
TMP="$(mktemp -d)"; trap 'rm -rf "$TMP"' EXIT
for entry in "${FILES[@]}"; do
  f="${entry%%:*}"; sum="${entry##*:}"
  mkdir -p "$TMP/$(dirname "$f")"
  curl -sSfL "$BASE/$f" -o "$TMP/$f"
  [[ "$(shasum -a 256 "$TMP/$f" | cut -d' ' -f1)" == "$sum" ]] || { echo "Checksum failed: $f" >&2; exit 1; }
done
rm -rf "$DEST"; mkdir -p "$(dirname "$DEST")"; mv "$TMP" "$DEST"; trap - EXIT
echo "SAM 2.1 model fetched and verified."
