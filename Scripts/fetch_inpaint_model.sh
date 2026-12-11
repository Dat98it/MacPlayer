#!/bin/bash
# Fetches the LaMa inpainting model (Core ML, Apache-2.0) into Resources/Models/LaMa.mlpackage when it is not there,
# from a pinned revision, and checks every file's SHA-256. The weights (215 MB) are over GitHub's file limit, so they are
# not in the repository. The installed app never downloads anything: the model is built into it.
set -euo pipefail
cd "$(dirname "$0")/.."
DEST=Resources/Models/LaMa.mlpackage
REV=5ed76e3799ab4cad31381750d29880c267477e18
BASE="https://huggingface.co/mlboydaisuke/LaMa-CoreML/resolve/$REV/LaMa.mlpackage"
FILES=("Manifest.json:c814fff3cedf827c044094545ef80b0280b6cb8dd0e5c0bcf69fd31921191e58"
       "Data/com.apple.CoreML/model.mlmodel:06a100ef99e0fd16326a3a8c4a687d13f7b26f544ea906a75338932d8554f953"
       "Data/com.apple.CoreML/weights/weight.bin:d0541f6044a94cd4982bfdac074fc1ccfe11d8f1f590c299d6b5071b501fc184")
ok=1
for entry in "${FILES[@]}"; do
  f="${entry%%:*}"; sum="${entry##*:}"
  if [[ ! -f "$DEST/$f" ]] || [[ "$(shasum -a 256 "$DEST/$f" | cut -d' ' -f1)" != "$sum" ]]; then ok=0; fi
done
if [[ $ok == 1 ]]; then echo "LaMa model present and verified."; exit 0; fi
TMP="$(mktemp -d)"; trap 'rm -rf "$TMP"' EXIT
for entry in "${FILES[@]}"; do
  f="${entry%%:*}"; sum="${entry##*:}"
  mkdir -p "$TMP/$(dirname "$f")"
  curl -sSfL "$BASE/$f" -o "$TMP/$f"
  [[ "$(shasum -a 256 "$TMP/$f" | cut -d' ' -f1)" == "$sum" ]] || { echo "Checksum failed: $f" >&2; exit 1; }
done
rm -rf "$DEST"; mkdir -p "$(dirname "$DEST")"; mv "$TMP" "$DEST"; trap - EXIT
echo "LaMa model fetched and verified."
