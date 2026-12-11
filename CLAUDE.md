# CLAUDE.md — MacPlayer: guide for AI agents

Read this file first. It is meant to let a new AI agent (or a new conversation) understand the whole project and keep developing it right away.
It is kept in the repository on purpose, at the maintainer's request. When you change the project, **update this file in the same change**.

## 1. What this is

**MacPlayer** (formerly *MacVideo*; old project files `.macvideo` still open) is a free (MIT) macOS app to **play, organise and edit videos, photos and sounds**,
all on the Mac: no account, no telemetry, and no network use except opening a web link the person pastes (0.15, File ▸ Open Link…; the only network code is
`LinkFetcher`/`Download` and AVPlayer playing that link). It is built with **SwiftPM only (no Xcode project, no Xcode installation, only the
Command Line Tools)**, Swift 6 toolchain with `swiftLanguageVersions: [.v5]`, macOS 15+, arm64 tested (Intel is not tested). No third-party libraries
(Apple frameworks only: AVFoundation, AVKit, CoreImage, CoreML, Accelerate, Vision, Speech, SwiftUI, AppKit).
Since 0.18, MIT-licensed UVR MDX-Net model data is bundled in `Resources/Models` (no third-party Swift/Python runtime).

- Remote: `git@github.com-dat98it:Dat98it/MacPlayer.git`, branch `main`.
- The current version is in `Resources/Info.plist` (`CFBundleShortVersionString`, plus `CFBundleVersion`). Installed copy: `/Applications/MacPlayer.app`.
- UI languages: English (the string keys) and Vietnamese (`Resources/vi.lproj/Localizable.strings`). The maintainer writes Vietnamese.
- Human docs (Vietnamese): `README.md` (features, build, tests), `docs/bao-cao-ban-giao.md` (handover report: what was built, tested, not done),
  `MacPlayer-Cai-dat-va-chia-se.md` + `docs/huong-dan-cai-dat.md` (install and sharing), `docs/*.md` (format matrix, benchmark, real-video test logs).

## 2. Standing rules from the maintainer (obey them)

1. **Talk to the maintainer in Vietnamese.** State a short plan before editing code. Report outcomes honestly: failing tests, skipped steps and
   things you could not verify must be said plainly. Never claim "tested" for what was only compiled.
2. **Never modify or delete the user's originals.** The app itself never writes over a video or photo (0.8.0 removed "replace original" for good);
   only the Playlists side renames / moves to the Trash, when the person asks. Trash only (Finder, recoverable), with confirmation. Rename/trash
   tests run only on copies you made. The user's real photo folder (`/Volumes/SS 990 pro/Folder/Ảnh`) is **read-only**.
3. **Never read, print, copy, index or commit secrets** (keys, tokens, credentials). Never fake signing, notarization, payment or any external info.
4. **No git commit/push and no git config changes unless asked.** When asked: `git add -A`, commit with per-command identity
   (`git -c user.name="Dat98it" -c user.email="dat98.it@gmail.com" commit ...`), **no** `Co-Authored-By` trailer, no `--force`.
5. **Every change to the app = a new version.** Bump `CFBundleShortVersionString` and `CFBundleVersion`, run `Scripts/make_release.sh`, update version
   and SHA-256 lines in `MacPlayer-Cai-dat-va-chia-se.md` (+ the version in `README.md`'s status line), copy `LICENSE` and the guide into `dist/`, move the
   old `/Applications/MacPlayer.app` to the Trash through Finder (`osascript -e 'tell application "Finder" to delete POSIX file "..."'`), `ditto` the new
   `build/MacPlayer.app` in, `codesign --verify --deep --strict`, and tell the maintainer to quit (⌘Q) and reopen the running copy. Patch step for fixes,
   minor step for features.
6. **Do not touch other apps** of the maintainer (AppClean, Mac-clean, ShelfDrop). `Apps Example/CapCut.app` exists only as a *feature reference*:
   take ideas, **never copy its code, assets or effects**, and skip anything that needs a network or cloud AI.
7. **UI testing without clicking by screen coordinates.** Capture only the MacPlayer window (`--snapshot`, or `screencapture -l <windowID>`).
   Do not drive the real mouse over the user's desktop.
8. Features must be **easy to use** (the maintainer's explicit requirement): sensible defaults, short Vietnamese captions, a Reset per group,
   no clutter, nothing destructive without confirmation.
9. Do not add AI "notes" files elsewhere in the repo; this `CLAUDE.md` is the one allowed exception.

## 3. Build, test, run

```bash
swift build                                  # debug build (output is very noisy with warnings; filter it, see below)
Scripts/test.sh                              # all tests (needs the TestingMacros plugin path; the script handles it)
Scripts/test.sh --filter ColorGradeTests     # one suite
Scripts/build_app.sh                         # build/MacPlayer.app (release, ad-hoc signed)
Scripts/make_release.sh                      # dist/MacPlayer-<version>.dmg/.zip/SHA256SUMS.txt (runs build_app.sh)
python3 Scripts/check_localization.py        # must end with "0 missing, 0 with wrong placeholders"
```

Useful filter for compiler output (BSD `sed`/zsh: no `\b`, quote globs, use `perl -pi -e` for word-boundary edits):

```bash
swift build 2>&1 | sed 's/\x1b\[[0-9;]*m//g' | grep -E "\.swift:[0-9]+:[0-9]+: error|Build complete|^error:" | cut -c1-300
```

Run the app against throw-away data and take a picture of its window (the video layer itself is not captured):

```bash
BIN=$(swift build --show-bin-path)/MacPlayer
mkdir -p /tmp/sb && MACPLAYER_START_TAB=color MACPLAYER_DEV_COLOR=curves,wheels "$BIN" --sandbox /tmp/sb --snapshot /tmp/out.png /path/to/photo-or-video
```

Other launch flags: `--selftest <dir with demo.mp4>` (real-app flows A–N, prints PASS/FAIL; needs `--sandbox <dir>`), `--real-media`, `--library`, `--real-photos`,
`--project-demo`, `--report-session`, `--fullscreen-check`, `--crash-export <src> <dir> copy|batch`, `--crash-autosave <src> <dir> x`, `--recover-check`.
`--snapshot` of a screen: `MACPLAYER_START_ROUTE=home|playlist|projects` (sandbox only); a project file on the command line opens the editor. Dev-only environment variables (read only in sandbox/dev paths):

| Variable | Effect |
|---|---|
| `MACPLAYER_START_TAB=<tab>` | open an inspector tab: `clips picture color mask effects timing transitions layers audio text subtitles export` |
| `MACPLAYER_DEV_COLOR=basic,curves,wheels,hsl,lut,blue` | put a sample grade on the picture and open those cards |
| `MACPLAYER_DEV_MASK=1` | sample heart mask on a blue backdrop |
| `MACPLAYER_DEV_TREE=<folder>` | playlist "Demo" from a folder, shown as tree (`MACPLAYER_DEV_SIDEBAR=list\|grid\|select\|play\|time\|rename`) |
| `MACPLAYER_DEV_ADD=a.mp4\|b.mp4`, `MACPLAYER_DEV_AUTOPLAY=1` | with a project file on the command line: add these videos, then start playing (sandbox only; to watch playback in a real window and capture it with `screencapture -l`) |
| `MACPLAYER_ONLY_THREE=<n>`, `MACPLAYER_THREE_PORTRAIT=1` | `--selftest`: run only flow G0 (new project of three videos, played in a window) n times; portrait = the maintainer's 1080×1918/1920 phone videos |
| `MACPLAYER_ONLY_SWITCH=1`, `MACPLAYER_SWITCH_MEDIA=a\|b\|c`, `MACPLAYER_SWITCH_PROJECT=<copy.macplayer>`, `MACPLAYER_SWITCH_PLAYING=1`, `MACPLAYER_SWITCH_CLICKS=1`, `MACPLAYER_SWITCH_DEBUG=1` | `--selftest`: run only flow G1 (switching between filters, transitions and colour in a window), with these videos or a copy of this project (copied again into the work folder; only its media is read), while playing; CLICKS clicks the tiles through the window (only works when the app is the active one, which a background run is not) |
| `MACPLAYER_ONLY_DRAG=1`, `MACPLAYER_DRAG_PROJECT=<copy.macplayer>` | `--selftest`: only flow G7 (how smooth a drag on the picture is) |
| `MACPLAYER_ONLY_LINK=1`, `MACPLAYER_LINK_BASE=http://127.0.0.1:<port>`, `MACPLAYER_LINK_LIVE=1`, `MACPLAYER_SHOTS=<dir>` | `--selftest`: only flow G8 (solo windows, links). Links need `Scripts/link_test_server.py <files> <port>` (Range, HEAD, failing routes); LIVE needs an ffmpeg live HLS in `<files>/live`; SHOTS writes window pictures. Without LINK_BASE only the solo part runs (it is also in the full run) |
| `MACPLAYER_ONLY_SOUND=1`, `MACPLAYER_SOUND_MEDIA=<dir>` | `--selftest`: only flow G9 (sounds and animated pictures: solo windows, playlists, projects, sound-only export); the dir adds real MP3/M4A/FLAC/APNG/WebP files |
| `MACPLAYER_ONLY_CANVAS=1` | `--selftest`: only flows G4 (text/shapes/pictures put and moved on the picture) and G5 (several selected, groups, locks, keys) |
| `MACPLAYER_ONLY_WORKSPACE=1`, `MACPLAYER_LIBRARY_TAB=media\|audio\|text\|filters\|transitions` | `--selftest`: only flows G2 (video editor workspace, drag-and-drop) and G3 (photo project workspace); start the library on that tab (snapshots) |
| `MACPLAYER_LAYOUT=list\|grid\|tree`, `MACPLAYER_TREE_FILES=list\|grid`, `MACPLAYER_PREVIEW_SCALE=0.75…3` | start with that sidebar setup (sandbox only) |
| `MACPLAYER_DEV_CROP`, `MACPLAYER_OPEN_POPOVER`, `MACPLAYER_TREE_SPEED_ONLY`, `MACPLAYER_LIBRARY_ONLY`, `MACPLAYER_KEEP_OUTPUT`, `MACPLAYER_DEBUG_*`, `MACPLAYER_AX_DEBUG`, `MACPLAYER_WAIT_ACTIVE` | self-test / debugging aids |

`macplayer-probe gen <out> [codec] [s] [fps] [gop] [WxH]` makes synthetic test videos. `macplayer-probe` (a CLI in `Sources/macplayer-probe`) measures and verifies media without modifying inputs (`matrix`, `bench`, `realcheck`, `cut`, `rpu`…).

## 4. Architecture

Four SwiftPM targets, dependencies only flow downwards:

```
MacPlayer (app, AppKit/SwiftUI)  ──►  MacPlayerMedia (AVFoundation / Core Image / Vision)  ──►  MacPlayerCore (pure Foundation)
macplayer-probe (CLI)            ──►  both
```

- **`Sources/MacPlayerCore`** — every *decision* and all value types. Foundation only, **no direct file I/O** (it goes through the `FileSystem` protocol; tests use
  an in-memory `FakeFileSystem`). Rational time (`MediaTime`), playlists/cursor/sort/layout/tree, selections, `Project` + `VideoLook` + overlays/sounds,
  safe-save planning, export planning/queue, subtitles, batch rename, colour math, masks, easing, sound FX model, preferences.
- **`Sources/MacPlayerMedia`** — AVFoundation/Core Image/Vision. **One renderer** (`CompositionBuilder` + `RecipeCompositor`) draws both the preview and the
  export, so what is seen is what is written. Also probing, thumbnails, exporters, noise reduction, sound FX, transitions, masks, stabiliser, speech.
- **`Sources/MacPlayer`** — a thin app layer. `AppDelegate` (opening/routing every file, menus, new project), `MainWindow` (each window has a
  `WindowRoute`: home / playlist / projects / editor / solo — one file on its own, 0.15), `EditorSession` (+ extensions) = one open thing: a **viewer** (role `.viewer`, watching a file
  from the playlist side, never edited or saved) or an **editor** (role `.editor`, a project file with undo history, autosave into the file via
  `ProjectFileWriter`, and every action); `NavigationViews` (Home, project list, editor header, empty states), `ProjectsController` (registry +
  card pictures), `ProjectActions` (rename/trash a project); `Inspector*.swift` = the right-hand tool panels; `PlaylistSidebar` + `PlaylistModel` = left panel; `TimelineView`; `SelfTest*.swift` (in-app self-test).
- **Tests:** `Tests/MacPlayerCoreTests` (≈378 tests, fast, pure) and `Tests/MacPlayerMediaTests` (≈216, real AVFoundation/Core Image on synthetic media made
  by `SyntheticMedia`/`Fixtures`; pixel-level checks).

### Key files by area

| Area | Files |
|---|---|
| Project model, undo | `Core/Project.swift` (`Project` with `kind` video/photo, `VideoLook`, `ColorAdjust`, `TimelineClip`, `AudioSettings`, `TextOverlay`), `ProjectRules.swift` (what may go into each kind; `ProjectUpgrade` for 0.7 files), `ProjectStore.swift` (JSON, `schemaVersion` 3, migrations, safe project-file writes, recovery), `ProjectRegistry.swift` (list of projects), `History.swift` |
| Playback | `App/PlayerController.swift`, `Core/PlaylistCursor.swift`, `App/TransportBar.swift` |
| Playlist UI | `App/PlaylistSidebar.swift` (list / grid / **tree** layouts, selection, batch tools), `PlaylistModel.swift`, `Core/FolderTree.swift`, `PlaylistLayout.swift` (`PlaylistLayout`, `TreeFiles`, `PreviewSize`, `ItemSelection`), `Core/BatchRename.swift`, `App/BatchRenameSheet.swift`, `FileActions.swift` |
| Render pipeline | `Media/CompositionBuilder.swift` (assembles AVComposition/AudioMix/VideoComposition), `Media/RecipeCompositor.swift` (`mainPicture`, `render`), `LookEffectsRenderer.swift`, `ColorGradeRenderer.swift`, `MaskRenderer.swift` (+`SubjectMasker`), `TransitionRenderer.swift`, `OverlayRenderer.swift`, `PhotoRenderer.swift` |
| Export | `Core/ExportQueue.swift` (`ExportJob`, `needsReencode`), `ExportOptions.swift`, `Media/ExportRunner.swift`, `ClipExporter.swift` (fast cut), `ReencodeExporter.swift` (exact), `Core/SafeSave.swift` |
| Colour | `Core/ColorGrade.swift` (curves, wheels, HSL, `LutRef`), `ColorGrading.swift` (math + cube), `CubeLUT.swift`, `Histogram.swift`, `App/InspectorColor.swift`, `EditorSession+Color.swift` |
| Cut-out | `Core/MaskAndBlend.swift` (`MaskSpec`, `MaskShape`, `LayerBlend`, `MaskGeometry`), `LookEffects.swift` (`ChromaKey`), `App/InspectorMask.swift` |
| Layers / animation | `Core/Overlays.swift` (`OverlayClip`, `OverlayTransform`, `OverlayKeyframe`, animation maths), `Easing.swift`, `Motion.swift`, `Elements.swift` (text/shape/sticker + `ElementAnimator`), `Transition.swift`, `App/InspectorLayers.swift`, `InspectorTransitions.swift`, `InspectorAnimation.swift`, `OverlayManipulator.swift` |
| Audio | `Core/SoundClips.swift`, `VolumeEnvelope.swift` (+`VolumeCurve`), `SoundFX.swift`, `Media/NoiseReducer.swift`, `SoundFXRenderer.swift`, `AudioAnalysis.swift`, `App/InspectorAudio.swift`, `EditorSession+Sounds.swift`, `VoiceRecorder.swift` |
| Time tools | `Core/SpeedRamp.swift`, `App/EditorSession+Timing.swift` (speed ramps, freeze frame, reverse via `ReverseRenderer`) |
| Sounds as media (0.16) | `Media/AudioCover.swift`, `App/NowPlayingView.swift`, `EditorSession.madeSource`, `addSoundsToTimeline`, `exportTimelineSound` |
| Photos | `Media/PhotoLoader.swift`, `PhotoRenderer.swift`, `App/EditorSession+Photo.swift`, `PhotoHostView.swift`, `PhotoCropOverlay.swift`, `InspectorPhotoExport.swift` |
| Subtitles / speech | `Core/Subtitles.swift`, `SubtitleBuilder.swift`, `Media/SpeechTranscriber.swift` (on-device) |
| Localisation | `App/Support.swift` (`L()`, `LF()`), `Resources/{en,vi}.lproj/Localizable.strings`, `Scripts/check_localization.py` |

## 5. Feature map (by release)

0.2.0 base: player, playlists, selections, fast/exact export, safe save + journal + crash recovery, project mode (timeline, 3 overlay lanes, keyframes,
transitions, speed ramps, freeze, reverse, stabiliser), text/shape/sticker elements with animations, subtitles (SRT/VTT, speech recognition), sound clips
(music/voice-over/effects, ducking, noise reduction), photos (crop/colour/effects/text, slideshow, export formats).
Then: **0.2.1** tree files as grid; **0.3.0** adjustable preview size + green "open" / accent "chosen" borders; multi-select, batch rename/trash, folder tree;
**0.4.0 Colour** (exposure/highlights/shadows/vibrance/tint, curves, 3 colour wheels, HSL by 8 ranges, `.cube` LUT, histogram, compare/copy/paste, apply to all clips);
**0.5.0 Cut-out** (subject removal via Vision, chroma key on the main picture, 6 mask shapes with feather/invert, backdrop colour, 10 blend modes for layers);
**0.6.0 Motion** (8 new transitions → 17 total, 6 easings per keyframe, rotation for layers and "zoom and move", arrive/leave animations for layers);
**0.7.1 Fixes** from running the app on real footage: AAC encoder bit rate now fits the sample rate (exact cuts of 22.05/24 kHz videos used to fail with -12651); shape and subject masks sit on the picture when it has bars; a delayed sound follows the clip's speed and ends with the clip; one `Project.allowsFastCut` for the Export panel and the plan; joined ranges honour "burn subtitles in"; cutting a zoom-and-move animation keeps its turn; freeze frames of any length (`VideoLook.minimumSpeed`); jobs restored after a crash start when asked and never block new jobs; audio-track picker shows the playing track; undo names are translated; speech error messages.
**0.8.0 Two sides** — Home with **Playlists** (watch only: play, rename, Trash; no inspector) and **Editing** (list of projects, new project asks the kind
and always where to save). Two project kinds: **video** (timeline) and **photo** (exactly one photo, plus text and logos). Quick mode removed (old
`.quick` files upgrade on opening, schema 3; the old file is copied to Recovery first). **"Replace original" removed** (code, UI, tests); old replace
journals are still recovered at launch and old queue jobs of that kind fail instead of running. Autosave writes the project file itself. Projects can be
renamed (the file) and moved to the Trash from the list.
**0.8.1 Fix**: the timeline strip of a project that started empty kept a near-zero width after videos were added (it looked frozen and flickered
while playing); the visible range is now `Core/TimelineViewport.swift` and follows the project's length. Self-test flow G0 covers it.
**0.8.2 Fix**: the tools' pictures (filter tiles, transition tiles, histogram) come from `EditorSession+ToolFrames.swift`: the clip under the playhead, read
quickly, once, cached; nothing is read while playing (the histogram used to decode an exact frame of the first video 4×/s and stall playback); tiles are drawn off
the main thread and kept across tool switches. Self-test flow G1 covers it.
**0.8.3**: choosing another transition *kind* (same length, compositor already on) goes through `EditorSession.chooseTransition` → `TransitionLive`
(RecipeCompositor, keyed by the incoming clip's `liveKey`, like `EffectsLive`): no preview rebuild. Adding/removing a transition or changing its length still
rebuilds. Everything clickable shows the pointing hand: `PointerControls.swift` shadows SwiftUI's `Button`/`Toggle`/`Picker`/`Menu`/`ColorPicker` inside the
module (each wraps SwiftUI's own control + `.pointerStyle(.link)`); views with `onTapGesture` add `.clickable()`. A new SwiftUI control initializer that the
shadow types do not offer fails to compile: add it to `PointerControls.swift` (or write `SwiftUI.X` explicitly).
**0.9.0 Editor workspace** (CapCut-like layout; CapCut was only looked at as a layout reference, nothing copied). A *video* project no longer uses the
window's inspector split item: `ContentViewController.buildWorkspace` → `EditorWorkspace.swift` (nested `NSSplitViewController`: `LibraryPanel` |
picture+transport | `PropertiesPanel`; below, full width, `TimelineToolbar` + `TimelineView`). Since 0.10 photo projects use it too (no timeline;
`buildPhoto`). The window's own inspector split item is no longer used by editors (`InspectorView` is unused by them); `toggleInspector`/`panelsCollapsed`
map to the workspace's Properties item.
- **Library** (`LibraryPanel.swift`): tabs Media / Audio / Text / Filters / Transitions. Files are only *referenced*: `Project.mediaBin`
  (`binStore`, optional, omitted when empty; `Core/MediaBin.swift`), `libraryItems` = bin + anything already used (old projects). Tiles drag file URLs;
  filters/transitions/text styles/stickers drag a `DragPayload` string (`macplayer:filter:noir`…).
- **Selection** (`EditorSession+Library.swift`): `EditSelection` (.none/.clip/.layer/.text/.sound), `select(_:)` keeps one kind selected;
  `InspectorTab.propertyTabs(for:)` decides the Properties chips. `selectedTextID` replaces TextPane's private selection. `deleteSelection`,
  `duplicateSelection`, `place(urls, videoIndex:at:lane:)`, `applyFilter(_:toClip:)`, `applyTransition(_:intoClip:)`, `addText(_:at:)`, `addSticker`,
  `moveText`/`trimText`/`moveSound`.
- **Timeline** (`TimelineView.swift`, rewritten): tracks ruler / main (filmstrip from `Filmstrip.swift`, sound band, badges) / Text / 3 layer lanes /
  Sound; height `TimelineView.projectHeight`. Click selects (empty space deselects + moves playhead), drag moves (snaps to playhead/cuts/ends), edges trim,
  ⌫ deletes, Esc deselects. Drops: `target(for:)` → `DropTarget`; `testDrop`/`testPoint` let the self-test drop through the real code.
- Self-test flow **G2** (`SelfTestWorkspace.swift`, `MACPLAYER_ONLY_WORKSPACE=1`); `MACPLAYER_LIBRARY_TAB=media|audio|text|filters|transitions` for snapshots.
**0.10.0 Photos on the main track, photo projects in the workspace.** A photo dropped on the main track (or added with +) becomes a clip of its own:
`Media/StillClip.swift` makes a silent 1-fps, 60 s H.264 `.mov` of it in `<support>/Stills` (name = hash of path+size+date; the photo is only read);
`SourceRef.stillOf` = the photo's path, `mediaPath` = what to show (use it for every displayed name). `resolveSources` remakes a missing still from the
photo; `relinkSource` takes a photo for such a source. `addPhotosToTimeline(_:at:)`. A photo dropped on a *layer line* is still a layer. Pace: a piece under
10 fps never sets the composition's frame rate (`firstFPS`) and forces the compositor (`hasStill`); `RecipeInstruction.containsTweening = true` (else
AVFoundation drew only the source's frames: 1 fps over a photo, frozen text animations); `ReencodeExporter` uses the composition's frame duration for its
rate. Photo projects: library tabs Pictures (→ photo, then logos) / Text / Filters; Properties shows all photo tools; `PhotoHostView.onDropPayload` takes
filters/text/stickers (`applyDropped`). Self-test G2 (+ photo clip, export pace, remade still, drags through the tiles' own `NSItemProvider`s via
`pasteboard(from:)`) and **G3** (photo workspace). Media tests `StillClipTests`.
**0.11.0 On the picture.** Text/stickers/shapes (`TextOverlay`) are selected, moved and resized right on the picture: `CanvasElements.swift`
(`ElementManipulatorView`, in `PlayerHostView.elements` and `PhotoHostView.elements`; frames from `ElementGeometry.baseRect` = the renderer's own text layout,
`OverlayRenderer.layout`; moved/scaled/turned like `OverlayLayer.visible`). A drag calls `EditorSession.placeElement(_:from:dx:dy:scaleBy:)` (one undo step,
coalesced; keyframed elements get a keyframe at the playhead) and pushes `ElementLive` (Media; read by `OverlayLayer` only when `live`, i.e. previews), so the
picture follows without a rebuild. Logos of photo projects use `OverlayManipulatorView` too (`PhotoHostView.layers`, `isActive` false while the crop frame is
out). Drops on the picture carry a position (`pictureFraction`): `applyDropped(_:position:)`, `addText/addSticker/addShape(_:at:position:)`,
`addOverlayPicture(_:center:)`, `addLogo(_:center:)`; new `DragPayload.shape`; the library's Text tab has Shapes. Photo crop on the picture is now opt-in
(`photoCropAdjusting` defaults to false; a ratio button turns it on). Fix: `NoticeBar` is two lines at most and the picture keeps ≥160 pt
(`keepPictureRoom`) — a message used to squeeze the picture to 0 height. Self-test **G4** (`SelfTestCanvas.swift`, `MACPLAYER_ONLY_CANVAS=1`), Media
tests `CanvasElementTests`.
**0.12.0 Several things on the picture; the freeze for real.**
- **Freeze (the real cause):** a filter/colour/transition/layer change while paused called `player.seek(to: currentTime)`; AVPlayer skips a seek to
  where it already is, so nothing was drawn until the playhead moved (measured: no frame within 5 s). `PlayerController.refreshFrame()` now hands the item
  a copy of its video composition (redraws the current frame at once, ~1 ms to the compositor; no seek, no decode). Never go back to seeking to the
  current time to redraw. Also: the session tells the panels about the playhead only 4×/s while playing (`lastTimeTick`; was 30×/s), and the timeline's
  playhead is a subview (`PlayheadView`) so the strip is not redrawn every frame. `CompositorStats` (Media) counts compositor requests for the self-test.
- **Library drags** use AppKit (`LibraryDragSourceView` via `.libraryDrag(writer, onClick:)`), not SwiftUI `onDrag`. The picture shows a target while
  something placeable hovers (`ElementManipulatorView.dropPoint`).
- **Selection of several:** `EditorSession.canvasSelection` (texts + layers; groups expanded by `Core/CanvasSelection.swift`), `selectCanvas`,
  `toggleCanvas` (⇧/⌘-click), selection frame on an empty part of the picture, `moveCanvas` (one undo step per drag), `nudgeCanvas` (arrows, a burst =
  one step), `duplicateSelection`/`deleteSelection` for several, `groupCanvas`/`ungroupCanvas`/`toggleLockCanvas` (Edit menu ⌘D ⌘G ⇧⌘G ⌘L, right-click
  `canvasMenu`, Properties header). `TextOverlay`/`OverlayClip` gained optional `groupID` and `locked`. Keys: `MainWindowController.handleCanvasKey`
  (⌫ ⌦ ← → ↑ ↓ Esc; with nothing selected on the picture the arrows still skip in time). An empty part of the picture now takes the mouse (selection
  frame); the photo's double-click zoom is forwarded, and a zoomed photo keeps its drag-to-pan (`takesEmptyClicks`).
- Timeline: texts that overlap in time share the Text line in rows. Self-test **G5** (`SelfTestSelection.swift`, runs with `MACPLAYER_ONLY_CANVAS=1`);
  G1 measures panel redraws, timeline draws and how soon a filter/transition reaches the picture while paused. Core tests `CanvasSelectionTests`.
**0.13.0** Adding text/shapes/stickers lives only in the library's Text tab (left); `TextPane` (right) is the list on the picture + the selected
item's settings (a "Style" menu restyles; a library style dropped *on* a text restyles it: `restyleText`, `ElementManipulatorView.textElement(at:)`).
Centring: `CenterSnap` (in `CanvasElements.swift`) snaps a dragged centre to the picture's centre or to the centre of a thing whose frame holds it,
and `CenterSnap.draw` shows pink lines with a label ("Giữa khung hình", "Giữa <name>"); used by single/several element drags and by layer drags
(`OverlayManipulatorView.things`). Positions from `placeElement` are rounded to 1e-6. Typing on the picture: double-click a text →
`ElementManipulatorView.beginTyping` (an `InlineTextField` over it; each change is an edit coalesced `inline-<id>`; Return ends, Option-Return new line, Esc
restores). Self-test **G6** (`centringAndTypingFlow` in `SelfTestSelection.swift`, also under `MACPLAYER_ONLY_CANVAS=1`).
**0.14.0** Library tiles no longer flicker while playing: files used but not in the bin got a new `BinItem` id at every look (now
`BinItem.stableID(for:)`; `ForEach(…, id: \.path)`; `MediaTile` starts from `LibraryThumbs`' cache). Shapes: `ShapeSpec.made(kind, width:, aspect:)`
sets the height from the picture's shape (a square was 18% × 18% of a 16:9 picture: a wide rectangle); 8 new `ShapeKind`s (diamond, pentagon,
hexagon, speechBubble, burst, checkmark, cross, ring — even-odd fill). 9 new `TextTemplate`s; `TextPreset` (app, `LibraryPanel.swift`: ready-made
texts with localized words; `DragPayload.preset`, `addPreset`); more stickers. Export: only the header's button, which opens `ExportSheet`
(`ContentViewController.showExport/closeExport`, `exportSheet`); `.export` is gone from the Properties tabs. `ExportPane` = frame per social network
(`Project.frameShape/frameFill/setFrame`, `Core/ExportPresets.swift`, new `CanvasPreset.portrait4x5`), one `ExportPreset` choice (quality + size),
save, an Advanced disclosure; buttons pinned at the bottom. Export sizes limit the **shorter** side (`RenderGeometry.outputSize(limitsShortSide:)`,
`ReencodeExporter`, estimate; the preview still limits the height). `MACPLAYER_OPEN_EXPORT=1` with `--snapshot` prints `SHEET_WINDOW <n>` for
`screencapture -l <n>` (a sheet does not draw into `cacheDisplay`).
**0.14.1** The library's Text tab shows one group at a time (`TextLibrarySection`: Styles / Presets / Shapes / Stickers, own tab buttons that
share the panel's width — a `.segmented` Picker asked for more width than the panel and pushed the column out; `MACPLAYER_TEXT_SECTION` for snapshots).
**0.25.2 Covered parts of kept things, cleaner fills.** `PhotoErase.masks`: a picked keep gives up `keepShrink` 1.6 × the small
growth where it meets a removed thing's raw SAM mask, and `keepShrinkOver` 12 × where the removed thing lies ON it (removed ∧ the keep
closed by `keepCloseShare` 4 % of the short side): a hand on a sleeve shades it well past the hand, and that shade stayed as a dark patch
with a hard edge; 12 × only there, because 5 × everywhere brought back red streaks along sleeves that merely border an arm. Painted keep
strokes stay exact. `EraseMask.fillingSmallHoles` adds unmarked islands ≤ (`holeShare` 2 % of the short side)² enclosed by the fill (a
strand of hair between two picked people stayed as a dark speck). `LaMaInpainter`: `keepBand` 3 % (was 1.5 %; a pink blob beside a
kept hand in 9656); the band is hidden only next to hole parts OUTSIDE the kept thing (`keepClose`). `crops`: groups whose marks overlap
are one; groups whose crops overlap are merged only when the joint crop is ≤ `mergeGrowth` 1.5 × the larger one (else filled apart, small
first, each seeing the others' marks as hole and the earlier ones filled): one crop of a whole 24 MP photo was enlarged ×7 and left a
bright spot on 9676's sleeve, while fully separate crops lost context for a foot next to an arm (dark smudge). `FillFinish`: `calm`
(step 0b) turns the fill's detail below `calmBand` 6 × the enlargement DOWN to the photo's own amount nearby (masked blur over
`calmReach` 8 × that), luma and colour separately (LaMa's 800-px brush marks became painted blotches and colour specks over bokeh);
`matchKept` (step 0, hole inside a keep: coarse colour from the keep, per-pixel hue gate `keptHue` 0.2); a texture `addDetail` pass
(band-pass between grain radius and 2 × enlargement, `textureCap` 24, sources keep only, targets within `textureReach` 50 × enlargement).
Tried and dropped: an automatic shadow grab next to picked things (dark pixels within reach bounded by light ones): it also took a dark
pot base between an arm and the floor; shadows are painted with the brush instead. A second LaMa pass in a closer crop (dark void);
texture band everywhere (shards in bokeh); shifted/wider crop for 9656's fan (same). The probe decodes with `PhotoErase.original` like
the app (CGImageSource decoding differed by 30 dB PSNR, so earlier probe tuning did not carry over). In-app checks: build the debug app
with `swift build --build-path <dir> -Xswiftc -O` (plain debug took 632 s for 9676 and the save timed out).
`PhotoErase.cacheKey` starts with `method` ("fill-0.25.2-r7"): BUMP IT whenever the same marks give a different picture — the
`macplayer-erased` cache survives updates, so 0.25.1's fills were shown again by the 0.25.2 debug app (found in the in-app check).
**0.25.1 Cleaner removals.** `PhotoErase.masks`: keep picks first; a remove pick is grown by max(0.5 % of short side, √area ×
`pickGrowBySize` 0.06, env `MACPLAYER_PICK_GROW`) — a blurred person's soft rim is not in the SAM mask and was drawn back as a ghost; then
− keep. `LaMaInpainter`: keep pixels within `keepBand` (1.5 % of short side, env `MACPLAYER_KEEP_BAND`) of the hole are hidden from the network
(it saw the kept sleeve's edge and drew a red sleeve on into the hole); they go back unchanged. `FillFinish`: the seam colour match is REMOVED
(a ring touching a kept red sleeve tinted the fill teal); grain = PatchMatch on coarse look + local detail amount (`detailMatch` 108), each
copied step capped ±`grainCap` 8, band radius ≤ `detailMaxRadius` 2 px (wider pasted swirls into bokeh), scaled to no more than the photo's own
detail around the hole (masked blur of |high-pass| over source pixels, radius 8r); rim ramp = `rampWidth` 2 × enlargement (was 0.75; hard
seam across a cushion). Env `MACPLAYER_DETAIL_STRENGTH/BAND/MAXR/MATCH`, `MACPLAYER_GRAIN_CAP`, `MACPLAYER_RAMP` are for tuning with the probe.
**0.25.0 Pick/keep objects, finished fills.** Core: `EraseClick{x,y,on}`, `ErasePick{clicks, keep}`, `EraseStep{strokes, picks, keepStrokes}`
(decodeIfPresent; a strokes-only step encodes exactly as 0.24.0 so projects and `macplayer-erased` cache keys are unchanged); `EraseStep.parse`
(probe/debug text: `x,y;…@r` stroke, `k:` keep stroke, `p:x,y,+;x,y,-` pick, `kp:` keep pick, `|` marks, `&` steps); `EraseMask.dilate`.
`FillFinish.finish` (per LaMa crop, full res): seam colour (masked-blur difference in a ring outside the hole spread inwards by normalised
blur), detail (PatchMatch from hole pixels to known pixels comparing the fill's low-pass with the photo's low-pass, 3×3 samples; adds the
matched pixel's high-pass; band radius = `detailBand` 2.0 × enlargement — 1× too faint, 3× patchy), rim ramp ~0.75 × enlargement, keep pixels
never change. A second LaMa pass at ~1:1 over the seam band was tried and REMOVED (it drew a dark smooth ghost of the removed arm). Media
`ObjectSelector` (SAM 2.1 Small, Apple Core ML: encoder 1024² once per picture key, prompt encoder + mask decoder per click set ≤14 points,
best of 3 masks, logits bilinear-upscaled, > 0). Models in `Models/SAM2/*.mlmodelc`, else env `MACPLAYER_SAM_MODELS`, else DEBUG
`Resources/Models/SAM2/*.mlpackage` (NOT in git; `Scripts/fetch_sam_model.sh` pins revision 883f5787…, `Scripts/compile_sam_models.swift`,
`LICENSE-SAM2.txt`, `SAM2.source.json`). `PhotoErase.masks(step, on:key:)` = strokes ∪ dilated remove picks (0.5 % of short side) − keep;
`apply(_:to:key:)` keys SAM by `stepKey(photoKey, steps before)`; `base/original/photoKey/pickMask`. `LaMaInpainter.fill(_:mask:keep:)` works in
an RGBA byte buffer (`PixelBuffer`), `infer` (Lanczos back to crop size), then `FillFinish`. App: `EraseMode {pick, brush}`, session
`eraseDraft/eraseMode/eraseKeep/eraseOverlay/eraseSelecting`, `eraseClick(subtract: ⌥, newThing: ⇧)`, `eraseUndoMark`, `refreshEraseOverlay`
(SAM masks at ≤1400 px coloured red/green); `EraseBrushView` draws overlay, strokes, click dots. Debug steps `erasemode:pick|brush|remove|keep`,
`eraseclick:x,y[,alt|shift]/…`. Probe: `erase … "<marks>" [mask.png]`, `segment <photo> <png> "x,y,+|x,y,-"`. test.sh isolates
`ObjectSelectorTests` with the other model suites.

**0.24.0 Remove objects from photos.** Core `Inpaint.swift`: `EraseStroke`/`EraseDot` (fractions of the upright photo, radius share of
the shorter side), `EraseStep` (one press of Remove), `EraseMask.rasterize/bounds`, `RGBImage`, `Inpainter` (multi-scale PatchMatch completion,
deterministic; kept only as the fallback: tried first at the maintainer's request and it left flat/blurred patches on real photos).
`VideoLook.erase: [EraseStep]?` (decodeIfPresent, in `changesPicture`). Media `LaMaInpainter`: LaMa (big-lama) Core ML, 800×800 BGRA + L8 mask
(255 = fill), `computeUnits .all`; `crops` groups painted pixels on an 8-px grid (near = 3 cells) → each group cut with `contextScale` 1.3×
its size (≥512 px; 2× blurred a 1700-px arm), scaled to 800, filled, scaled back, blended with a Gaussian-soft mask; groups whose crops overlap
are merged; everything outside the mask is untouched. `PhotoErase.apply` (LaMa, else `Inpainter`), `mask` (grown by 0.4 % of the short side),
`cleaned(source:steps:)` = full-size upright result cached in memory (3) and `tmp/macplayer-erased/<fnv>.png`; `PhotoRenderer.export` uses
it as the base before crop/colour, so preview = export. App: `InspectorTab.erase` (photo projects only; `tabs(for: .video)` excludes it),
`ErasePane` (InspectorErase.swift: brush size, Remove (Return), Clear Painting, Restore Original Photo, progress), `EraseBrushView` over
`PhotoHostView` (takes the mouse only while `photoEraseEditing`; strokes drawn in one 45 % red transparency layer clipped to the photo; brush
ring), session `erasePending/eraseBrush/eraseProgress/erasedBase`, `applyErase` (one undo "Remove Objects"), `restoreErasedPhoto`;
`renderPhoto` shows the photo whole and upright with no texts/logos while painting, and uses `erasedPreview` (the cleaned photo scaled to the
preview). Model files: `Resources/Models/LaMa.mlpackage` is NOT in git (weight.bin 215 MB > GitHub's limit): `Scripts/fetch_inpaint_model.sh`
fetches revision 5ed76e37… of huggingface.co/mlboydaisuke/LaMa-CoreML and checks SHA-256 (also run by `build_app.sh`);
`Scripts/compile_inpaint_model.swift` compiles it into the app; `LaMa.source.json`, `LICENSE-LaMa.txt` (Apache-2.0) ship with it. Release
DMG ~227 MB. `Scripts/test.sh` runs `PhotoEraseTests` with the vocal suite (alongside, a timing export test went over 5 s).
Vision instance masks (person/foreground) were tried for tap-to-select: they merged the baby and the adult's arm into one, so not used.
Debug: `MACPLAYER_DEV_NEWPROJECT` now makes a photo project from a photo; `MACPLAYER_DEV_DO` steps `erasetool`,
`erasepaint:x,y;x,y@r/…` (through `EraseBrushView`'s own mouse handlers), `eraserun`, `photosave:<folder>:<name>`, `winshot:<png>`;
`macplayer-probe erase <photo> <new.png> "<strokes>" [mask.png]` (release builds need `MACPLAYER_LAMA_MODEL=<package or mlmodelc>`).

**0.23.7** PiP ±10 s now hide only under 300 pt (was 380): the maintainer's usual 373-pt window showed `⏮ ⏸ ⏭` and took ⏮ ⏭ for the
old 10 s buttons ("I don't see the video buttons"). Dev aid `MACPLAYER_PIP_NARROW=<pt>` for the `pipsteps` narrow picture.

**0.23.6** PiP previous/next video. Core `PlaylistCursor.hasNext/hasPrevious(isPlayable:)` mirror `next(userInitiated: true)` /
`previous` without moving (test compares them with real steps over 80 mode/repeat/position/unplayable cases). App `PlaylistModel.canStep(forward:)`
(same guards as `advance`/`previous`), `MainWindowController.playsFromPlaylist`, `pipVideoSteps()`, `stepVideo(forward:)` (sets itself as the
list's host first, so the owner window steps even from another app). `PiPControlsView` row ⏮ 30 · ↺10 34 · ▶︎ 44 · ↻10 34 · ⏭ 30 centred, gap
3.5 % of the width (8–20); ±10 hidden under 380 pt or live; ⏮⏭ only for a playlist window; `refreshSteps()` on show and on hover; a disabled
`PiPButton` is at 35 % and keeps the arrow. Dev aid token `pipsteps` (with `pipwatch`, `MACPLAYER_PIP_SHOTS=<dir>`): logs `PIPSTEPS` states,
clicks ⏭ then ⏮ through the panel, pictures wide and at 300 pt.

**0.23.5** PiP follows the next video: `MainWindowController.setSession` calls `PiPController.beginHandOver(from:)` before
`finish(old)` (so `sessionClosing` keeps the panel, black content) and `finishHandOver(to:)` after (`defer`): polls every 0.1 s until the
new player reports a picture size → `show(s)` (new `PiPView`, same panel/corner, aspect follows); a song (`isSoundOnly`), photo, project
or nothing within 10 s → close. `info`-based `isSoundOnly` is false until the file is probed, hence waiting for `presentationSize`.
Dev aid `MACPLAYER_DEV_TREE=<dir> MACPLAYER_DEV_SIDEBAR=list,pipwatch` (+`MACPLAYER_START_ROUTE=playlist`, fresh `--sandbox`): plays the
list through the real path (attaches the first window as host: a background run's window is never key), floats it once, logs `PIPWATCH`
lines to stderr. Reproduced on 0.23.4: closed at the 2nd video while playing.

**0.23.4** PiP drag: `PiPView.mouseDown` → `window.performDrag(with:)` (the window server moves it). The old `nextEvent` loop moved the
window from the main thread, which also updates times/bar/editor ~30×/s: the window trailed the mouse in jerks (maintainer report).
`PiPController.windowDidMove` (ignoring its own `placing` setFrames) polls every 50 ms until no mouse button is down, then
`snapToCorner`. Debug `pipmove:dx,dy` (origin only, as the window server does) and `pipgrab` (a press on the picture).

**0.23.3** PiP seek bar: `PiPScrubber` (flipped; 18 pt tall hit area along the bottom, 3→5 pt line and 5→7 pt knob on hover/drag;
click = exact seek, drag = `player.scrub` ≤30/s then an exact seek on release; time labels above from `player.$currentTime`, the length
from `session.duration` passed in; hidden for live). `PiPControlsView.control(at:)` = buttons or the bar. `PiPButton` now acts on mouse
DOWN (its own tracking waited for the release; a synthetic release right after `screencapture` ran was missed and the click did nothing).
Debug `pipseek:0.5` / `pipseek:0.2>0.7` (press, 10 drags, release through `panel.sendEvent`).

**0.23.2** PiP buttons are AppKit (`PiPControlsView`, flipped; `PiPButton`: `acceptsFirstMouse` true, round layer, pointing hand set
from an `.activeAlways` tracking area — cursor rects only work in the key window, and the non-activating panel rarely is). SwiftUI
buttons in that panel spent the first click making it key: every button needed two clicks. `PiPView.hitTest` hands a point to
`controls.button(at:)` converted into the flipped controls view (unconverted, the top buttons missed). 10 s back/on (`skipSeconds`,
hidden for live), ← → in the window. Debug `pipclick:<close|back|rewind|play|forward>` = one mouse down/up through `panel.sendEvent`
(up posted first) with the panel not key; `pipcursor`.

**0.23.1** PiP controls: `NSHostingView.safeAreaRegions = []` + `.ignoresSafeArea()` — the hidden (full-size) title bar made SwiftUI keep
its height free, so the shade and top buttons started a band below the top edge. Debug step `piphover[:off]`.

**0.23.0 Picture in picture** (like Arc). Core `PictureInPicture.swift`: `PiPRect`, `PiPCorner`, `PiPPlacement`, `PiPLayout`
(`key(linkHost:)` = "site:<host>" without www., else "files"; `defaultWidth` ¼ screen 320–640; `size` keeps the aspect, ≥240, ≤60 % each way;
`frame` in a corner 16 pt in; `nearestCorner`), `PiPAuto` (`opens` only when enabled+playing+picture+not open; `closesOnReturn` only if it
opened by itself). Prefs `pipAutomatic` (default on), `pipPlacement(for:)`/`setPipPlacement` ("w|corner" per key, ≤50).
App `PictureInPicture.swift`: `PiPController.shared` (one at a time; `open(for:automatically:)`, `close(pause:)` — × pauses, `returnToWindow`,
`windowBecameKey` (back to the owner closes an automatic one; another main window becoming key floats the last key window's playing video,
like switching tabs), `appResignedActive` (AppDelegate `applicationDidResignActive`), `windowMiniaturized`, `sessionClosing` (called first
thing in `EditorSession.close()`, so another file/Home/closing the window/trashing the project all close it)); `PiPPanel` (non-activating
`NSPanel`, `.floating`, `canJoinAllSpaces`+`fullScreenAuxiliary`, `hidesOnDeactivate` false, hidden title bar, `contentAspectRatio`);
`PiPView` = a second `AVPlayerView` on the same `AVPlayer` + SwiftUI `PiPControls` shown on hover; its own drag loop (`nextEvent`) moves
the window, then `snapToCorner` (screen under the window's middle; `window.screen` lags) saves the placement; live resize end does the same;
double-click = back, Space = play/pause. Entry points: transport-bar button (`pip.enter`), View ▸ Picture in Picture ⌃⌘P
(`togglePictureInPicture`, title flips to Exit…), right-click: `canvasMenu` returns a PiP-only menu when nothing is selected and appends
it otherwise; viewers get it through `MenuPlayerView` (an `AVPlayerView` whose `menu(for:)` asks `canvasMenu`). Sandbox runs never float by
themselves unless `MACPLAYER_DEV_PIP` is set (sandbox prefs are in memory). Debug `MACPLAYER_DEV_DO` steps `play`, `pause`, `pipmenu`
(through the real menu item), `pipkey`, `pipleave`, `pipother`, `pipdrag:dx,dy`, `pipsize:w`, `pipshot:<png>` (screencapture -l of the
panel; the video IS captured), `pipright`, `pipclose`, `pipback`, each printing `DEV_PIP` state. Not covered by a real mouse/keyboard:
the drag loop, hover, live resize, the AppKit notifications themselves (their handlers were driven directly).

**0.22.14** Goal by call: a paired replay opening 3–25 s before the call is the goal's own (VSC 0-2: ball in at 2640, replay
2648–2657, GOAL 2664) → start = open − 13.2 (not before the previous taken moment); 41 s before the 0-1 call a replay was an earlier
chance, hence 25 s. Each goal's call is searched from the previous goal's `firstNew` (FC98 1-5/2-5, 80 s apart, shared one call and
2-5 was dropped since 0.22.12; 7/7 again). Tests `aGoalReplayedBeforeItsLateCallStartsAtTheLiveGoal`, `twoGoalsCloseTogetherKeepTheirOwnCalls`.
Verified on a whole-match copy of the VSC project in `--sandbox` (the maintainer's MacPlayer was open): find → make → export.

**0.22.13** Complete goal replays: `replays` matches whole-frame wipes plus the central 6×3 part of the 16×9 thumb for floating
logos, using local motion too. Collects all brief recurring logo faces, merges sightings, then pairs openings/exits (the old first
template lost rotating-logo exits). Goal-call lead stays 12 s; the first paired replay after the call (up to 60 s, before another
goal's lead-in) extends the tail when `withReplays`, with 1.2 s for the exit animation. Disabling replays keeps the short live moment.
Pregame/half-time recap replays do not become ordinary chances. No new media pass or model. Real VSC read-only copies and signal
replay harness: `~/AI-Coding-Stack/overlay/MacPlayer/replay-20261118`.

**0.22.12** Highlight: only the opening kick-off and full time, no half-time or second-half kick-off; ordinary action is also confined
to play (not the break/restart). Goal-call lead-in is 12 s, not 60 s: the earlier VSC attempts were missed chances, confirmed against
the commentary, not goals with a late GOAL sting. `LineupReader.isTable` recognises Vietnamese/English team-sheet headings in the
existing OCR pass; `HighlightAnalyzer.lineupBoards` refines those neighbourhoods every 2 s. `HighlightSignals.lineupBoards` overrides
the earlier row-based ceremony. Both tables stay together; up to 30 s of the spoken tail is kept (8 s sustained quiet can end it),
split continuously at the opening kick-off if the reading runs into play. Without a table, row-based detection stays as before.
Real-project tests run on copies under `~/AI-Coding-Stack/overlay/MacPlayer/highlight-20261118`, with `--sandbox`; originals stay read-only.

**0.22.11** `HighlightSignals.peaks` (dBFS per step) from `AudioAnalysis.levels` (rms + per-frame peaks; reads 2 channels when the
sound has them, frames = (L+R)/√2 = AVFoundation's own mono mix, measured equal to 0.08 dB; the mono mix reads a sound alike in both
channels 3 dB over its real peak); `evenGain` ≤ −2 − peak. The 0.22.10 VSC export had 466 samples at full scale (+4 dB on a clip peaking
at −0.5 dB); now none. Debug: `highlight` prints all suggestions (* chosen, ↺ replayed), `export` waits 30 min, new step `quit`.
FC98 half-time end flips between 2704 and 2709 s with the 0.2 s grid (a ~0.35 s pause between words at 2703.8): seen in old dumps too.

**0.22.10** Added call−60…call+8; superseded by 0.22.12 (the earlier VSC attempt was not the goal; do not restore that minute of padding).
A lone replay graphic
(end−start < 4 s; a small corner logo is often seen once) gives a replayed moment from 24 s before it to 4 s after (it may open or close the
replay). Not replayed set pieces in many-camera broadcasts stay suggestions (VSC 97:24 corner; the crowd sound did not rise: no extra signal found).

**0.22.9 Pro broadcasts.** Core `BoardWatch` (ScoreReader.swift; `TextFrame` keeps Core free of CoreGraphics): team-name pair on one row →
gap anchored on the median of 5 sightings → 48×12 picture per look → stroke columns (vertical brightness change), two widest runs = the
digits → per side a lasting change (3 of 4 next looks, old look not back twice within 5 min; bits at the 10/90 % midpoint) = a goal for that
side; used only when `ScoreReader` reads none; counted from 0-0 if the first kick-off is seen, else labelled with the team. `ClockReader.periods`
joins pieces whose clock ran on with the video (±10 s). Goals: paired replays only (end−start ≥ 4 s), else `loudestCall` (≥12 dB over the
middle in the 2 min before the new score; moment call−40…call+8), else the old peak rule. Many cameras (≥30 cuts/h): dangerous set piece only
if a replay opens ≤45 s after the kick or a goal ≤90 s after. Analyzer `wordBoxes`, `grid(cols:rows:)`. Paths with "|" break the
`MACPLAYER_*_FILES` lists: use a symlink.

**0.22.8** `setPieceKicks` no longer asks for people (a night corner far off: whole-frame Vision found nobody); no cap on dangerous set pieces (a cap of 6 dropped a real one).

**0.22.7** `setPieceKicks`: still = 8 s mean < 0.6×usual with ≤2 s above 0.9×usual and people; kick = next 3 s mean ≥ max(2.5×still, usual) and first second > 1.5×still (a far-off free kick at 15:57 of the sample match: no unbroken 6 s, burst only 1.6×usual). Set pieces start 8 s before the kick; `kickCrowd` matched by kick time.

**0.22.6** A replayed moment with a set-piece kick between 2 s before its start and the replay is a set piece (`.setPiece` event, named "Set piece"), starting at min(12 s before the replay, kick − 6 s).

**0.22.5 Set pieces and clip names.** `setPieceKicks` (≥6 s still < 60 % of usual change with people, then a second ≥1.8×), only in play,
not within 90 s after a goal; `HighlightSignals.kickCrowd` from `HighlightAnalyzer.crowds` (6-part Vision count 3 s / 1.5 s before; ≥7 =
dangerous → `.setPiece` event, ≤6 kept; goal kicks had 3–5). Goals without a replay take the LAST moment ≥90 % of the window's top.
`keepHighlights(names:)` splits touching moments and names pieces; app `EditorSession.highlightNames`. Test runs on copies must use
`--sandbox` (non-sandbox runs register the copies in the maintainer's project list); real projects only when asked, backed up right before.

**0.22.3 Automatic highlight.** No length/padding controls: `HighlightFinder.autoChoose(seconds:)` (events always; whole ≈10 % of the
video, 30 s–8 min; play budget = rest, at least min(60, 2 %): replayed first, then score ≥ ½ best) and `shortlist` (chosen + 15 best others,
time order); moment padding from the action's own rise (>15 % of peak, ≤6 s, +2 s) and fall (>20 %, ≤4 s, +1 s), 2.5–12 s. UI "Highlight"
(EN key "Highlight"; "Highlights" is the colour control), `HighlightSettings` only `withReplays`, list = chosen rows + DisclosureGroup
"More suggestions". Debug `highlight[:noreplay]`. 0.22.4: the "More suggestions" words are a button (macOS DisclosureGroup only opens on its arrow). Real-click
testing: AX reports frames of rows clipped by a ScrollView (a click there lands on what is below); a window covered by another gives a stale
`screencapture -l` picture — check results in the AX tree and the saved project file.

**0.22.2 Match events.** Core `MatchReading.swift`: `ClockReader` ("mm:ss" at the place read most; running = clock advances with the video
±2 s; kick-off counted back from the look before; `periods()`), `MatchWord`/`WordSpotter` (THẺ VÀNG/YELLOW CARD, THẺ ĐỎ/RED CARD, VAR, accent-
folded, one per kind a minute), `peopleInARow(feet:)`. `HighlightSignals.periods/marks/lineups`; `MatchEventKind` (walkout, lineup, kickoff, goal,
cards, check, substitution, halfTime, fullTime) on `Moment`/`HighlightFound.event`; `choose` keeps every event. `HighlightAnalyzer.lineups`: a second
pass (AVAssetImageGenerator 960 px every 2 s, 10 min before the first kick-off) counting people in a row over
6 overlapping parts (whole-frame Vision finds 0 of a lined-up team at night; ≥7 in a row = lined up; play gives 3–4). Runs of lined-up looks:
first = walk-out, second = line-up on the pitch. Goals 25 s before their replay + the replay (`withReplays`); `evenGain` sets each kept clip to −20 dB average (−9…+4) with 0.12 s fades.
Half-time ends at the first 0.4 s pause in the talk after the clock stops (≤15 s: whistle + "end of the first half", not the score);
full time at the first 2 s quiet (≤40 s: the result read out); no farewell (the maintainer found the end too long). Line-up runs until the loudspeaker is silent ≥6 s (≥20 dB under; readers pause 2–4 s between names), else +60 s, before kick-off. Partial
videos: `MatchPeriod.kickoffSeen` (standing clock before, or ≤60 s, or ≤60 s past a 5-min mark; at the video's first clock look only ≤60 s or
≥20:00 and ≤15 s past a 5-min mark); whistle events only if the video runs ≥20 s past the clock stopping; walk-out only before a seen
kick-off. A second half counting from 30:00 with "HIỆP 1" shown at the break is handled. Nothing is tied to one match: all from the video's own clock,
score, rows and words. Not done: line-ups read aloud (needs Vietnamese speech, blocked here), cards shown only by the referee's hand.

**0.22.1 Goals and replays.** Core `ScoreReader` (Vision words every `readEvery` 10 s at `longSide` 960 — digits on a red box are not read at
512/768; `parse` takes "0 1"/"2-5"/"1:0", not "mm:ss"; the place read most often; a goal = one side +1 (≤2) read twice) → `HighlightSignals.goals`.
`HighlightFinder.replays` (16×9 RGB `thumbs` per sample; high-motion samples matching ≥3 others, every showing < 2.5 s, ≥4 showings; pairs
4–40 s apart). `moments` returns `Moment` (goal label, replayed): goals = 18 s before the replay nearest the first read of the new score
(fallback: top of the 90 s before), replayed = 12 s before other replays, nothing inside replays; `choose` always keeps goals. A pixel-only
scoreboard watch (stable squares) was tried and dropped: replays cover the board right after goals and dark night fields hold still too.
`HighlightAnalyzer` clamps its read range to the file (a clip end rounded up past it gave -11841). Debug `MACPLAYER_DEV_NEWPROJECT="<video>|<path>"`,
`MACPLAYER_HIGHLIGHT_DUMP=<file>` (per-sample signals + `.thumbs`). Measured on an 86-min night livestream: 7/7 goals read, 22 replays (7 of 15.4 s = the goals).

**0.22.0 Best moments (highlights).** Core `Highlights.swift`: `HighlightSignals` (per `step` of source: motion, loudness dB, people area or nil,
person speed), `HighlightFinder.cuts(motion:)` (spike > 3.5× the median of ±3 and > 0.08), `scores` (robust z of motion 0.45 / person speed 0.3 /
sound rise over its 8 s median 0.25; ×0.3 where nobody is within ±1 s; 1 s smoothing), `moments` (peaks that are the top of ±`minGap` 2 s, grown while
>40 % of the peak plus `before`/`after`, 2.5–10 s, never across a cut or into another), `found(in:clipStart:signals:)` (speed-aware), `normalize`,
`choose(target:)` (best first until ≥90 % of the target, nothing that makes it >110 %), `TimelineCuts.keepHighlights` (the complement as
`SilenceFound`s through `removeSilences`; clips not looked at stay). Media `HighlightAnalyzer.signals` (AVAssetReaderVideoCompositionOutput at
512 px and `step` 0.2 s — one decode pass, upright via preferredTransform; luma grid ~64 across; Vision bodies every 1 s; `AudioAnalysis.rms`;
`detector` stub; cancellable). ~60× real time. App `EditorSession+Highlights.swift` (signals kept per clip so length/padding changes need no new
look; `makeHighlight(toBeat:)` one undo step, optionally `BeatSync.fitClips`; `markHighlights`), `InspectorHighlights.swift` `HighlightCard`,
Basic ▸ "Best moments" (EN key; "Highlights" is already the colour control). Debug: `MACPLAYER_DEV_DO` `highlight[:seconds]`, `makehighlight`;
`MACPLAYER_HIGHLIGHT_FILES=a|b` (+`MACPLAYER_HIGHLIGHT_OUT`) media test prints moments of real videos.

**0.21.1** `PersonTracker.pick(_:near:)` follows one person (boxes ≥ ¼ of the biggest; nearest to the last within 0.2, else the biggest);
`PersonSample.main` = biggest person (for measuring); `Reframe.path` takes the median of 5 looks first, defaults dead zone 0.06 / speed 0.6 /
smoothing 0.6; `autoReframe` sets the dead zone to 12 % of the visible share. Measured on the maintainer's landscape home videos (9:16 from 16:9):
biggest person in view 76 % of looks vs 38 % for a centred frame. Paths typed by hand on the Lexar volume must be in the stored (decomposed) form:
AVURLAsset fails on the composed spelling there (-17913). Speech recognition aborts a test process (no usage text): check words in the app.
Dev aids: `MACPLAYER_TRACK_FILES`, `MACPLAYER_SILENCE_FILES` tests; `MACPLAYER_DEV_DO` steps `export:<folder>[:name]`, `wordcheck:<a;b>`.
Silences keep `padAfter` 0.2 s / `padBefore` 0.3 s (0.15 each clipped soft word onsets: checked against word times). SFSpeechRecognizer fails with
"Siri and Dictation are disabled" when Dictation is off (shown as `SpeechError.dictationOff`); SpeechAnalyzer (macOS 26) has no Vietnamese.

**0.21.0 Follow people, copy style, cut silences.** Core `Reframe.swift`: `VideoLook.reframe: [ReframeKey]?` (source-time keys of where the
middle of a filled frame is, 0…1 of the edited picture), `Reframe.center`, `Reframe.path` (bridge gaps, 1 s average, dead zone, speed limit,
thinning), `Reframe.edited` (crop + quarter turns). `RecipeCompositor.mainPicture` shifts a `.fill` placement by it (clamped, no edges; source
time = `plan.sourceStart + (time − rangeStart)·speed`), in `changesPicture`, not a still frame. Media `PersonTracker` (AVAssetImageGenerator 640 px,
`VNDetectHumanRectanglesRequest` then faces; area-weighted middle of the 3 biggest; `detector` stub for tests; ~50 frames/s).
App `EditorSession+Reframe.swift` (`autoReframe(to:only:)`: `setFrame(shape, .fill)` + a path for clips whose edited aspect differs >4 %),
Basic ▸ Follow people. NB `mdls` reports the stored, not the displayed, size: the maintainer's football videos are all portrait.
Core `StyleCopy.swift`: `ClipStyle` (parts colour/effects/frame/speed/transition/motion; speed paste follows with `followSpeed`), `TextStyle`
(text↔text font/size/colours/flair, shape↔shape fill/stroke, animations always). App `EditorSession+Styles.swift`, Basic ▸ Copy style, element
Style card, Edit ▸ Copy/Paste Style (⌥⇧⌘C/V; ⌥⌘V is Add Overlay Video). Core `Silences.swift`: `SilenceFinder.silences` (dB between the 10th and
95th percentile, `sensitivity` of the way up; none if the range is <12 dB; `pad` kept), `found(in:)`, `TimelineCuts.removeSilences` (split around,
delete with ripple, later first). App Audio ▸ Silences (`SilenceCard`: list, listen, check, cut). Debug: `MACPLAYER_DEV_DO` steps `reframe[:16x9]`,
`silence`, `cutsilence`, `copystyle:<n>`, `pastestyle[:all]`. `SyntheticMedia.generate` blocks ignore a late call after finishing (crashed the
media test process once).

**0.20.1 Language switch.** `App/Language.swift`: `AppLanguage` (system/en/vi, UserDefaults `MacPlayerLanguage`), `L()`/`LF()` read the chosen
`.lproj` (lock-guarded cache; a debug build reads `Resources/*.lproj` from the source folder), `LanguageState` posts `.appLanguageChanged`:
each window's `ContentViewController.reloadForLanguage()` rebuilds its screen, `LanguageRoot(...)` wraps the other hosted windows (sidebar,
Settings, Queue, export sheet, link panel, vocal removal), and the menu bar gets new titles copied in place from `buildMenu(install: false)`.
Gotchas found: `buildMenu` used to move the one shared Open Recent menu into the new menu, and `NSApp.windowsMenu` was reassigned — dropping
such a menu left AppKit pointing at freed memory (crash a moment later in an unrelated timer). Never replace `NSApp.mainMenu` for this.
The debug binary shares the app's defaults domain (`local.macplayer.app`): delete any key a test run sets.
**0.20.1** `BeatTracker`: local period per 12 s window (±45 % of the overall, smooth), double tempo when the halfway points are ≥0.6 of the
beats (`lastHalfwayRatio` for measuring), bpm from the mean gap; `timelineBeats(every: 0)` = half beats ("Every half beat").
`followReorder`: texts and cues follow the clip under their middle when ≥60 % lies over it (clamped to it). Debug: `MACPLAYER_DEV_FLOAT=1`
keeps the test window above other apps (real-mouse tests); the scratch click tool must check the window under each point and never send keys.
Real-song check aid: `MACPLAYER_BEAT_FILES=a|b Scripts/test.sh --filter tempoOfRealSongs` (tempo, beats on onsets vs half-beat-shifted).

**0.20.0 Layer order, beat sync, captions.** Core `LayerOrder.swift`: one stack for texts (`TextOverlay.z`) and layers (`OverlayClip.z`, copied to
`LayerSpec.z`); key = z, else lane (0–2) for layers and 1000 for texts; `move(_:_:in:timed:)` writes places −n…−1 so things added later land on top;
`RecipeCompositor.render` and `PhotoRenderer.render` draw layers and texts merged by key (subtitles always on top); `CanvasElementsView.hit` picks by the
stack. App: `EditorSession.arrange/canArrange`, Edit menu + canvas menu (⌥⌘] ⌥⌘[ ±⇧), `ArrangeRow` in the element and layer panels.
Core `BeatSync.swift`: `BeatGrid` on `SoundClip.beats` (file seconds), `SoundClip.timelineBeats`, `BeatTracker.track` (autocorrelation tempo weighted
around 120 bpm + Ellis DP), `BeatSync.fitClips` (moves each clip's end to the nearest beat within one beat step — never further: a real 1-hour clip under a
2-minute song was cut to 2 minutes before that limit; extends only up to the source; keeps the song's own length), `addMarkers`. Media `BeatDetector`
(11.025 kHz mono, 1024/256 STFT, band-weighted spectral flux — low bands ×2 or hi-hats win — beat times + ¾ window). App `EditorSession+Beats.swift`,
Audio ▸ Beat tab, timeline ticks on songs, snapping of moves and edges to beats/markers (`TimelineView.snapPoints`, `snappedEdge`).
Core `Captions.swift`: `CaptionWord` (`SubtitleCue.words`, seconds from the cue start), `CaptionStyle`/`CaptionLook` on `SubtitleStyle.caption`,
`timedWords` (stored when the word count still matches, else by length), `activeWord(at:)`, `SubtitleBuilder.captionCues`, `splitIntoCaptions`.
Media: `OverlayRenderer.captionBox` (highlight range, box, scale; `ringPercent` = heavy outline drawn behind the letters), `OverlayLayer.captionState`
(word + pop scale, also in `StillFrameKey`). Fonts must cover Vietnamese: AvenirNext-Heavy does not (default AvenirNext-Bold).
`TimelineRipple.followReorder` (things wholly over one clip go with it) and `followSpeed` (scaled inside the clip, shifted after); `moveClips`,
`setClipSpeed` (slider coalescing with `trimBase`). Debug: `MACPLAYER_DEV_DO="beats|fit:2|speed:3:2|move:2,3>0|front:layer|caption:box|seek:9|wait:5|undo"`.
Never send key events (CGEvent) to "the test app" from a shell: they go to whatever app is in front (a ⌘Q may have quit the maintainer's MacPlayer, 0.20).

**0.19.0 Quick cuts on the timeline.** Core `TimelineCuts.swift`: `TimelineCuts.trim(_:clip:at:removing:ripple:)` (Q = `.beforePlayhead`,
W = `.afterPlayhead`; source time of the frame shown, snapped like `splitAtPlayhead`; nil within a frame of an edge), `delete(_:clips:ripple:)`,
`range(in:from:to:)` (⇧-click). `TimelineRipple.remove(span)/insert(at:length:)/followTrim(of:leftEdge:before:)` move texts, layers (video
layers advance their source start, keyframes shift), sounds (sourceStart + volume curve), markers and subtitle cues: things across a cut get
shorter and play on, things starting inside start at the cut minus their head, things wholly inside are kept at the cut (subtitle cues wholly inside
are dropped). App: `EditorSession.trimAtPlayhead(_:)`, `timelineFollows` (UserDefaults `MacPlayerTimelineFollows`, default on; toolbar toggle
"Follow"), `deleteTimelineClips` uses `TimelineCuts.delete`, `trimClip` restarts every move from `trimBase` (the project at the press; cleared by
`endCoalescing`) — the left edge used to accumulate each move. Keys Q/W in `MainWindowController.handleKey` (no ⌘⌥⌃). Debug aid
`MACPLAYER_DEV_KEYS="3:q,4600:w,trim:1:L:1/2/3"` (keys through `testKey`, edge drags through `trimClip`; prints `DEV_CUT` lines). Core `TimelineCutsTests`.
**0.18.0 Instrumental extraction.** File ▸ Remove Vocals, the solo-file header and Audio inspector open `VocalRemovalWindow`.
This is a file-to-file tool: it never edits a project or source. `VocalRemover` decodes audio in fixed-size stereo 44.1 kHz chunks,
`VocalSTFT` implements MDX's centred periodic-Hann complex STFT (6144 / 1024 / 256), Core ML predicts the instrumental directly,
and sign-inversion denoise removes network bias (silence otherwise produced noise). Context is trimmed before adjacent chunks are written.
The AAC 256 kb/s result goes through `SafeSaver`, duration verification, then a move into place. Cancellation propagates to the worker;
closing the tool or quitting waits for cleanup. Heavy processing runs off the main actor. Original and existing destination files are refused.
`Resources/Models/Instrumental.mlpackage` is UVR Inst HQ 3, Core ML conversion by Gyoom (MIT), pinned at revision
`aa27ab16896fdb298cdb73cceb76c950e7580c00` of `https://huggingface.co/gyoom/UVR-MDX-CoreML`; provenance and license are alongside it.
`Scripts/compile_vocal_model.swift` verifies SHA-256 pins and compiles it into the app's `Resources/Models/Instrumental.mlmodelc` at build time.
The installed app never downloads a model or uploads audio. Debug builds/tests can compile the source package; release builds require the bundle.
Media `VocalRemovalTests` cover STFT phase/amplitude/boundaries, known voice versus known music, silence, mono/48 kHz/chunk boundaries,
cancellation cleanup, no-audio input and protection of originals/existing files. The small voice fixture is locally synthesised, not user audio.
Default `Scripts/test.sh` runs the Core ML suite separately from the rest: sharing the GPU made the existing <5 s export check take
6.25 s instead of 0.32 s. All tests still run; speed thresholds are unchanged. Explicit filters retain their normal behaviour.
Self-test **G11**: `MACPLAYER_ONLY_VOCALS=1 MACPLAYER_VOCAL_SOURCE=<read-only song/video>` (optional `MACPLAYER_VOCAL_OUTPUT`,
`MACPLAYER_VOCAL_SNAPSHOT`) with `--sandbox <dir> --selftest <media-dir>` exercises the real UI save/cancel path and SHA-256 checks.
CLI: `macplayer-probe instrumental <source> <new-output.m4a> [model]`. Quality varies with the mix; dense/reverberant vocals can remain.
**0.17.4 Clip frames.** `PicturePane.canvasShapeBinding/canvasFitBinding` edit only `Project.activeLook`; the old video bindings called
`setFrame`, overwriting every clip. Optional `VideoLook.clipCanvas` gives the selected clip its own frame, rendered by `RecipeCompositor.mainPicture`
inside the fixed output canvas (including when the first clip is selected). Nil keeps legacy rendering. `canvas` still determines the finished
frame; Export's explicit `Project.setFrame` resets clip overrides and applies its choice to all clips. A nondefault fit also needs the compositor.
Core `ExportPresetTests` cover isolation, persistence and old JSON; Media `ClipCanvasTests` compare pixels in previews and exports for first/last clips.
Real window, debug build: `MACPLAYER_DEV_SELECT=clip4 MACPLAYER_DEV_CANVAS=9x16[:fill] MACPLAYER_DEV_SEEK=<s>` (goes through the same bindings).
Self-test **G10**: `MACPLAYER_ONLY_CLIP_CANVAS=1 MACPLAYER_CANVAS_PROJECT=<project> MACPLAYER_DEV_NOSHARP=1` with `--sandbox <dir> --selftest <media-dir>`
uses a copy, reads real source media, exercises the inspector's actual bindings, checks unchanged neighbour frames, selection, undo/redo and saving.
**0.17.3** A screen-size rebuild never runs while playing (it stopped the picture ~0.5 s; G9 "plays in its window" caught it):
`rebuildForScreenPixels` sets `pixelsRebuildWaiting`, `pausedRebuildIfWaiting` (from `$isPlaying`, looked at on the next main turn because the
publisher fires before the value changes) does it on pause. `MACPLAYER_DEV_NOSHARP` now also turns off `screenPixelsChanged`. G9 checks the paused size.
**0.17.2 Sharp things on the picture.** (1) Previews render at the player's pixel size (`CompositionBuilder.build(screenPixels:)`,
`previewMaxPixelHeight` 1800; `PlayerHostView.layout` → `EditorSession.screenPixelsChanged`, rebuild after 0.4 s when >12% off; exports unchanged;
`MACPLAYER_DEV_SIZES`, `MACPLAYER_DEV_WINDOW=WxH`, `MACPLAYER_DEV_NOSHARP`). (2) `OverlayLayer.visible` draws an element scaled up (own scale, pop,
pulse) on a canvas k× bigger (quarter steps, ≤3×, ≤5760 px) and maps it with ONE transform (scale st.scale/k) — a 1/k transform followed by a k one
came out as soft as a plain blow-up; the cache is bounded by pixels. (3) `RecipeCompositor.scaledSharply` (Lanczos under 0.75×) for layers. Media `SharpnessTests`.
**0.17.1 Tabs in the settings panel.** `PaneSection` + `SectionTabBar` (PanelButtons.swift): one group of a pane at a time, a dot on groups
that differ from the defaults; the choice per pane is `EditorSession.paneTabs` / `paneTab(_:_:)` (kept across selections). Used by the
element pane (`TextPane.sections`: look/flair/time/place/anim/motion/keys/list; `flairControls` split out of `textControls`), `LayersPane`
(`layerSections`: place/look/anim/motion/keys; `lookCards`, `arriveCard`, `soundCard`, `loopCard`, `keyframeCard`), `PicturePane`
(`pictureSections`), `ColorPane` (`colourSections`; `section` shows only the chosen one, always open; the histogram is a tab), Effects,
Timing, Mask, Audio (a selected sound opens on "music"). Debug aids `MACPLAYER_DEV_SELECT=text|layer|clip`, `MACPLAYER_DEV_TABS="element:motion,tool:color"`.
**Testing on real projects — lesson (0.17.1):** take the backup *right before* each run and compare the file's hash first; restoring an
older backup overwrote edits the maintainer had made in the meantime (recovered from the app's own restore point,
`Recovery/<project id>/snapshots/*.json`, minus the one sticker the test had added).

**0.17.0 Editor fixes and additions (tested on the maintainer's real projects, not the sandbox, at their request).** The maintainer asked
to use their real projects directly: back them up first (`scratchpad/project-backups-*` with SHA256.txt), run the debug binary *without*
`--sandbox` on the project file, and copy the backup back after each run (check the hash). Debug-only aids in `AppDelegate.openProject`
(`#if DEBUG`): `MACPLAYER_DEV_DROP` ("sticker:🔥@x,y|text:neon@x,y|shape:star@x,y|picture:/p.png@x,y" through `applyDropped`/`addOverlayPicture`),
`MACPLAYER_DEV_TYPE` (+`_END`), `MACPLAYER_DEV_LOOP`, `MACPLAYER_DEV_STRETCH`, `MACPLAYER_DEV_PLAY`, `MACPLAYER_DEV_HISTORY`, `MACPLAYER_DEV_OLDPAUSE`,
`MACPLAYER_DEV_QUIT_AFTER` (terminates cleanly — killing it left a crash copy in the real Recovery folder once; that copy was moved to the Trash).
- *See-through things on drop*, two causes found in real windows: (1) entrance fades/animations start at the playhead, so a paused editor drew
  them at alpha 0 — `ElementAnimator.state(of:at:settled:)` and `OverlayAnimating.state(at:settled:)` skip fade/in/out; previews use it while
  `ElementLive.paused` (set from `player.$isPlaying`; frame redrawn on pause); exports never; (2) a layer started at the raw playhead, after
  the start of the frame shown (21.487 vs 21.467 s), so that frame left it out — `shownFrameStart(_:)` snaps every add-at-playhead (texts,
  stickers, shapes, presets, layers) down to the preview's frame grid.
- *Typing on the picture*: `beginInlineTyping`/`endInlineTyping` lift the text (`CanvasLift`) while its field is open, edits use
  `refreshPreview: false` (it rebuilt the whole preview per key), one rebuild at the end; `fitTypingField` grows the field.
- *Free stretch*: `OverlayTransform.stretch` (height multiplier, decodeIfPresent 1), `drawnAspect`, `EditorSession.layerAspect` = drawn,
  `ownLayerAspect`; `OverlayDrag.stretch(edge:)`; `OverlayManipulatorView` side handles (`edgePoints`, `.stretch` mode); `drawLayer` scales non-uniformly.
- *Header*: `EditorHeader` `onHome`, back/forward (undo/redo with step names), `HistoryList` popover (`History.undoLabels/redoLabels`,
  `EditorSession.undo(steps:)/redo(steps:)`).
- *Templates*: `TextTemplate` 35, `ShapeKind` 33 (`isHollow` for ring/frame; `ShapeOutlines.path` for SwiftUI tiles `ShapeOutline`), stickers 120+.
- *Motion*: Core `ElementLoop`/`ElementLoopKind` (13 kinds, `offsets(at:)`), `TextOverlay.loop`, `OverlayClip.loop`, `LayerSpec.loop`;
  applied in both state functions (also when settled); `editableState` ignores it; `nothingMoves` treats it as moving. UI `LoopMotionControls`.
Not run this time: the sandbox self-test (G1–G9), at the maintainer's request; unit tests and real-window checks were run instead.

**0.16.4 Faster exports (all video projects).** Measured first (`macplayer-probe songexport|videoexport`, release build): time is linear in
frames; the H.264/HEVC encoder is the main cost, drawing second. Three changes:
- `RecipeCompositor.startRequest` hands over the previous output again when `StillFrameKey` (same instruction, the very same source buffer,
  kept alive with the key so its pool cannot refill it, same per-time states of texts/cues/picture layers) matches; nil for transitions, video
  layers, stabiliser, motion, previews (live). `StillFrameKey.reused` counts.
- `ReencodeExporter`: `RepeatSkipper` leaves out frames byte-identical to the last written (sampled rows first, then full compare, padding
  ignored), writes one at least every `maxGap` 1 s, appends the last held frame at the end and `endSession(atSourceTime: duration)` (without it
  a 2 s export came out 2.5 s). VFR output. Encoder: `PrioritizeEncodingSpeedOverQuality` + `RealTime` false (HEVC 1080p60: 25.3 → 16.8 s).
  `ReencodeJob.skipsRepeatedFrames` (default true).
- `CompositionBuilder`: an export where every piece is a still (cover, or a made video ≤ 1.5 fps) and `nothingMoves` (no transition, motion,
  stabiliser; texts with fade 0 and no animation/keyframes; picture layers only, unkeyed, unfaded) uses `stillPace` = 4 fps.
Tests that read frame *times* must decode (`outputSettings` with a pixel format): stored samples are shifted by the reorder delay (B-frames),
which made a correct file look like it lost its first second. Results: song 3:42 29.4 → 1.2 s, 79 min ~10.5 min → 20.8 s (via the queue).
Media `FastExportTests`; `StillClipTests`/`AudioCoverTests`/G2 check pace per part instead of a constant 30 fps.

**0.16.3 Song texts visible at 0:00; song ends export.** `SoundTitles` texts have `fade: 0` (with 0.3 they were fully see-through at the
first frame, which is where a new project opens: the maintainer saw only their hover frames). The cover video gets one more picture 1/30 s before
the end (`times` in `AudioCover.make`): with a picture every 5 s, the end of a song had none and an export of it failed with "no frame to
compose". Cover versions: `AudioCover.cachedURL(for:version:)` (1 = "cover|" 0.16.0/1 with words, 2 = 0.16.2, 3 = current);
`resolveSources` remakes an older one (`olderVersion`), adds `SoundTitles` texts to a version-1 project with no texts, sets fade 0 on
version-2 song texts (`SoundTitles.isSongText`), counts in `upgradedCovers`. G9 on real songs exports the first second (white title pixels at
0:00) and the last two seconds; `macplayer-probe tags <files>` prints what is read from songs.

**0.16.2 Editable song texts.** A project's cover video has no words any more (`AudioCover.picture(words: false)`: tile centred,
`centreFromBottom` 0.6; cache key `cover2|`); the title and "artist · album" are added as ordinary `TextOverlay`s by Core `SoundTitles.overlays`
(y 0.775 / 0.885, Helvetica Neue, shadow) in `makeProjectFile` and `addSoundsToTimeline` (`madeSource` now also returns the tags). The person
reported they could not edit the title in the middle of the editor (it was drawn into the cover). G9 types over the title on the picture.
Old 0.16.0/0.16.1 projects keep their existing cover file (with words) while it exists.

**0.16.1 Checked on real songs.** `AudioCover` copies MP3 as it is too (AAC/ALAC/MP3; decoded samples identical, checked at 5 points of
a 79-min mix) and writes the cover once every `pictureEvery` = 5 s with a key picture every `keyEvery` = 15 (79 min: 21 s / 596 MB → 4.3 s /
113 MB). Such a video is 0.2 fps: `Timecode.format`/`parse` clamp fps to ≥ 1 and `MediaInfo.frameRateForStepping` falls back to 30 under
1 fps — it divided by zero and **crashed** the editor window (G9 now shows the sound project in a window; the check was shown to crash
without the fix). Ogg Opus/Vorbis play on macOS 27 (`AudioFiles` + link lists; `OggS` sniff); WMA is refused (`MediaLink` unsupported).
Animated pictures as layers: `StillClip.makeLayer` = HEVC-with-alpha video (`*.alpha.mov`), added by `addAnimatedLayer` as a video layer
with `stillOf`; resolve/relink remake it. Solo/viewer Edit buttons: `.fixedSize()` (a long name squeezed "Edit" to "E"),
`EditButtonIcon` (scissors / wand.and.stars; `pencil.and.scissors` does not exist on macOS 27 and showed no icon). `reopen(at:)` seeks
before showing. `openSolo(url:autoplay:)` starts videos and sounds at once (Finder/Open/Recent); `LinkActions.openSaved` passes false. `macplayer-probe cover <sound> <dir>` times a cover. G9: `MACPLAYER_REAL_SOUNDS=<dir of copies>`; G8 plays sound links
(`/song.mp3`, `/voice.opus`, `/soundnoext` = FLAC as octet-stream, in `Scripts/link_test_server.py`).

**0.16.0 Sounds and animated pictures.**
- *Core:* `MediaKind.audio` (`MediaFiles.kind` → video / image / audio; `AudioFiles.candidateExtensions` in `MediaBin.swift`), so playlists, folder
  scans and solo windows take sounds; `PlaylistItem.isAudio`. `ProjectRules.canAdd` lets a video project take sounds (they become clips).
  `SourceRef.soundOf` (optional, like `stillOf`): a sound on the main track; `mediaPath = stillOf ?? soundOf ?? path`, `isMade`.
  `PhotoFormat.keepsAnimation` (GIF and PNG). `MediaLink.sniff` knows fLaC / WAVE / AIFF / caff / ftypM4A.
- *Media:* `AudioCover` — `info(of:)` (title/artist/album/artwork from common metadata), `picture(for:)` (1920×1080 cover: artwork on a
  blurred copy, or a card whose colours come from the title hash, `palette(for:)`), `make(from:)` = H.264 1 fps cover video + the sound
  (AAC/ALAC copied, anything else decoded and written as **Apple Lossless**), cached in `macplayer-covers` (temp), named by path|size|date.
  `StillClip.make` now makes an **animated** video for GIF/APNG/WebP animations (`makeAnimated`: frames at their own delays, repeated to ≥60 s,
  ≤1280 px; cache name includes `|anim`), `defaultLength(for:)` (whole animation, repeated to ~3 s when shorter), `isMade(url)` (inside the
  stills/covers folders). `CompositionBuilder` treats made videos as fps 1 (never sets the pace; forces the compositor). `PhotoExporter`
  writes an **animated PNG** when the format is PNG and the source is animated. `AudioExporter.exportTimeline` = whole timeline's sound
  (CompositionBuilder with `frameAccurate: true`, video tracks removed, AppleM4A preset with the audio mix).
- *App:* `NowPlayingView.swift` (`EditorSession.isSoundOnly`, `NowPlayingModel`; Core Image–blurred backdrop, not a SwiftUI blur, which
  window snapshots miss) lies over the picture of a viewer whose file has no picture (`ContentViewController.soundCover`, a
  `PassThroughHostingView`); the "audio only" notice is gone; solo windows of sounds use `MainWindowController.soundPicture` 800×450.
  `EditorSession.madeSource(for:)` (sound → `AudioCover`, picture → `StillClip`) is used by `makeProjectFile` and `addSoundsToTimeline`;
  `place()` puts sounds on the main track only when the timeline is empty (else under it as music). `resolveSources` remakes a missing cover,
  `relinkSource` handles `soundOf`. `splitAtPlayhead` does not snap to frames on made sources (a cover has one picture a second).
  `editViewedFile`: an animation asks Photo Project / Video Project. Export window: **Sound Only (.m4a)** (`exportTimelineSound`). Playlist
  rows show sound artwork; Info.plist declares `public.audio`.
- Self-test **G9** (`SelfTestSound.swift`, `MACPLAYER_ONLY_SOUND=1`, `MACPLAYER_SOUND_MEDIA=<dir>` with song.mp3 (tags+cover), plain.m4a, hi.flac,
  long.mp3, anim.gif, anim.png (APNG), anim.webp — made with ffmpeg/gif2webp; without it a WAV and a GIF are made). Media tests
  `AudioCoverTests`, `AnimationClipTests`; Core `SoundMediaTests`. `PhotoAnimationTests.anOtherFormatKeepsTheFirstFrameOnly` now uses TIFF.

**0.15.2 Edit menu fix.** `buildMenu`'s `add(..., target: nil)` fell back to `self`, so Cut/Copy/Paste/Select All, Close and Minimize went to
the app delegate (which has none of those): ⌘X ⌘C ⌘V ⌘A ⌘W ⌘M did nothing in any field or window, since long before 0.15. Now
`add(..., firstResponder: true)` leaves the target nil. The self-test's "every menu item has something to act on" let it through (it only
asked whether a target was set); it now checks that the target responds, and that a target-less item is one a text view or a window answers.
G8 sends ⌘V/⌘A through the main menu (or, in a background run with no key window, along the window's responder chain); 0.15.1's test called the
field's `paste` directly and missed the bug. **When testing a shortcut, go through the menu, never call the receiver directly.**

**0.15.1** Open Link: no Paste button; the field takes the keyboard when the window opens (`LinkPanel.focusField()` finds the SwiftUI
`NSTextField`, selects what is in it), ⌘V/right-click paste go into it; `LinkPanelModel.text` cleans a paste (`cleanPasted`: first non-empty line,
trimmed). G8 pastes through the field editor (`LinkPanel.fieldEditor`) and puts the person's clipboard back.

**0.15.0 Solo windows and web links.**
- *Solo:* `AppDelegate.open(urls:)` sends ONE media file to `soloTarget()` (the visible empty Home window, else `newWindow(show: false)`) →
  `MainWindowController.openSolo(url:)` → `showSolo(_:)`: `setSession(_, fromPlaylist: false, solo: true)` (route `.solo`), `fitToPicture` (Core
  `PlayerWindowSizing.contentSize`: a pixel a point, small pictures grown to 640, ≤80%×85% of the screen; the bars' height is
  `ContentViewController.chromeHeight()` = `chromeViews` fitting heights + `timelineHeight`), then shown. Solo windows clear the
  "MacPlayerMainWindow" autosave name, have `soloMinimum` 480×340, close with their file (`closeVideo` with no target), and grow back to 900×560 when
  sent to another screen. Header `SoloHeader` (`SoloViews.swift`), `PhotoBar(solo: true)` hides playlist buttons. Launched by Finder for a file
  (`launchIsDefaultUserInfoKey == false`) → no Home window first (one appears after 1.5 s if nothing opened). File actions use
  `EditorSession.localFileURL` (nil for links), never `sourceURL`.
- *Links:* Core `MediaLink.check` (verdicts: ok/page(site)/problem; Dropbox `raw=1`; `kind(ofContentType:)`, `sniff(_:)` first bytes,
  `suggestedFileName`), `RecentLinks`, `AppPreferences.recentLinks`. App: `OpenLinkPanel.swift` (`LinkPanel.shared`, `LinkPanelModel.open()`:
  `LinkFetcher.inspect` HEAD → GET range fallback, html → error, unknown → sniff; photos fetched into `<support>/LinkCache` (cleared at launch and when
  their window closes) → `EditorSession.openRemote` → `soloTarget().showSolo`). `EditorSession.remote: RemoteSource?` (+ `playbackMIME` for
  octet-stream), `linkSave: LinkSave` ("Download…", `Download` writes `.name.download` then renames; an existing file is trashed). `PlayerController`
  `load(streaming:mimeType:)` never awaits the network (selection groups in a Task, guarded by `item.asset ===`; awaiting them hung Open Link on a
  stalled server), publishes `isWaiting`, `isReady`, `bufferedUntil`, `isLive` (indefinite duration), `presentationSize`; a stall watchdog
  (`stallTimeout` 20 s, no progress while `!isReady || isWaiting`) sets `failure`. `LinkOverlay` (spinner / error card with Try Again) sits in a
  `PassThroughHostingView` with `sizingOptions = []` (it used to stretch the window). Live streams: timeline height 0, `TransportBar` shows play +
  LIVE only; it also has a compact layout (`ViewThatFits`). `refreshSourceState` skips links. Info.plist ATS allows arbitrary loads (+ media, local
  networking) so http:// links work.
- *Fix:* `RecipeCompositor.mainPicture` indexes the stabilizer plan with `floor(t·fps + 1e-3)` (the frame shown), not rounding — exports were
  intermittently shakier than the source (`StabilizerTests` flaked: 2/9 on the old commit, 8/9 on this tree before the fix, 0/9 after).
- Self-test **G8** (`SelfTestLink.swift`), Core `MediaLinkTests`; `Scripts/open_with_test.py` now expects route `solo`.

**0.14.4 Hover-only dashed frames.** `ElementManipulatorView` and `OverlayManipulatorView` used to stroke a faint dashed frame around *every* unselected
element/layer; on a sticker with its outline off it read as a border of the sticker itself. Now each view has a tracking area (`hoverPoint`) and only
the topmost item under the mouse gets the dashed frame (none while dragging). Selected items keep their solid frame. Self-test G4 checks it
(`testHover(at:)`, `testDashedIDs`). Editor-only UI: exports never had it.

**0.14.3 Lifted drags.** 0.14.2 still asked AVPlayer for a frame per move (reassigning `videoComposition`), and the picture lagged behind the frame
on a real mouse. Now the first move of a drag *lifts* what moves: `CanvasLiftLayers` (one per view: `ElementManipulatorView`, `OverlayManipulatorView`)
asks `EditorSession.liftPicture(_:pic:scale:)` for its pixels, drawn by the preview's own code (`CanvasLift.element` / `CanvasLift.layer` in
RecipeCompositor.swift), puts them in a `CALayer` and only moves/scales it (`liftPlacement`) at every move. `CanvasLift.set(ids)` makes the compositor
(`live` only) and `renderPhoto` leave those ids out; `beginLift` asks for one frame. `commitDraft(_:keyed:whenShown:)` pushes the final `ElementLive`/
`LayerLive`, clears the lift, asks for one frame and calls `whenShown` (the view removes its pictures) once the compositor drew a frame (or the photo's
`photoShownGeneration` arrived) plus 1/30 s, 0.5 s at most. Not lifted (still the 0.14.2 path): video layers, layers with a blend or a cut-out subject,
anything while playing. A lifted layer is drawn above texts until the drop. `MediaTime(CMTime)` takes an invalid time as zero (a project whose media
are all missing crashed on its first seek). G7 now checks the lifted picture against the mouse, no player frame while moving, the drop, and a logo drag.
**0.14.2 Smooth drags on the picture.** A drag no longer edits the project at every mouse move: the views build a draft from the project as it was
at the press (`EditorSession.place(_:in:from:…)`, `setOverlayValue(_:in:_:)`, `CanvasSelection.nudge` on a copy) and call `showDraft(_:ids:)`, which
sets `canvasDraft` (read by both views through `canvasProject`, redrawn on `.canvasDraftChanged`), pushes `ElementLive`/`LayerLive` and asks the player
for a frame at most once per 1/60 s (`refreshFrameSoon`; a photo re-renders at most every 1/30 s, `renderPhotoSoon`; `renderPhoto` draws
`canvasProject`). The drop calls `commitDraft(label, keyed:)`: one edit. `ElementManipulatorView` caches text layouts (`rectCache`). Self-test **G7**
(`SelfTestDrag.swift`, `MACPLAYER_ONLY_DRAG=1`, `MACPLAYER_DRAG_PROJECT=<copy>`): 90 moves — no panel redraws, frame on the mouse, one undo step.
**0.7.0 Sound** (8 voice presets + manual bass/mid/treble/pitch/room/echo through an offline AVAudioEngine render, hand-drawn volume curve per sound clip).

## 6. Rendering and data-flow rules that are easy to break

- **Preview = export.** Anything visual must live in `RecipeCompositor` / the `*Renderer` helpers so both paths draw it. `mainPicture` order: stabiliser → crop →
  rotate/flip → fit/fill placement → *cut-out* (chroma key → subject mask → shape mask, shown over the backdrop: `look.backdropHex`, else blurred copy, else black)
  → colour (`ColorGradeRenderer`: basic CIColorControls/temperature, then one `CIColorCube`) → zoom/move (+rotation) → effects (filter, sharpen, blur, vignette). `render` then
  composites layers (lane order; chroma → subject → mask → placement → border → rotation → opacity → blend), then text/subtitles; clip transitions blend two `mainPicture`s.
- All `CIContext`s here use **no colour management** (`workingColorSpace: NSNull()`), so values are the stored, gamma-encoded ones. Use `CIColorCube`, not `…WithColorSpace`.
  CGImage → CIImage keeps row 0 at the top (do not flip masks drawn into bitmaps).
- **Live preview overrides** (`EffectsLive`, `ColorLive`, `LayerLive`, keyed by clip id, read only when `plan.liveKey != nil`) let sliders update without rebuilding the preview.
  The first edit that needs the compositor still rebuilds. Exports never read them. `PiecePlan.subjectMode` is `.previewVideo` in previews, `.exportVideo` otherwise, `.photo` for photos.
- **Audio pipeline** (`CompositionBuilder`): source → noise-reduced copy (`NoiseReducer`, cached) → FX copy (`SoundFXRenderer`, cached, made when the effect is chosen
  — `make:false` in previews, `make:true` when exporting) → composition track → `AVAudioMix` ramps from `VolumeEnvelope.points` (gain × fades × ducking × hand-drawn curve).
  Cached copies live in the temp folder (`macplayer-denoised`, `macplayer-soundfx`).
- **Backward compatibility is mandatory.** New fields on saved types (`Project`, `VideoLook`, `ColorAdjust`, `OverlayTransform`, keyframes, `SoundClip`, `AudioSettings`) must open old
  files: optional properties, or custom `init(from:)` with `decodeIfPresent`. Add a test that decodes an old JSON string. Bump `ProjectStore`'s schema only for structural migrations.
- Fast cut is decided in one place: `Project.allowsFastCut` (Core). Do not copy that test elsewhere.
- Speed is never clamped to a different minimum in different places: use `VideoLook.minimumSpeed`.
- Audio sync offset (`AudioSettings.offsetSeconds`) is counted in seconds of the *finished picture*: a delay is made after the clip's speed is applied (see `CompositionBuilder`).
- A mask on the main picture is made as big as the placed picture (`mainPicture`), because `MaskRenderer.apply` puts a mask on the picture's own corner.
- `ExportJob.needsReencode` must include any new setting that changes picture or sound, or a "fast cut" would silently drop it.
- **Project kinds:** a photo project uses the top-level `look`, `overlays` and logos in `overlayClips` (image kind, no time); a video project keeps
  `look`/`audio` neutral and edits each `TimelineClip`. Every way of adding media asks `ProjectRules.canAdd` first. `Project.mode` exists only to
  read 0.7 files (never written). Paths are compared with `PathUtil.same` (file names arrive in either Unicode form).
- **Autosave** goes through `ProjectFileWriter` (one write at a time, older writes dropped, crash copy first, then the project file checked against its
  last fingerprint so a change made elsewhere is never overwritten). `ProjectStore` only ever writes `.macplayer`/`.macvideo` files and its own folder.
- **Safe save** (never weaken): export to a temp file next to the target, verify (opens, duration, tracks, first frame decodes), then move into place;
  always a NEW file, never the source (compared with `PathUtil.same`), never over an existing file unless confirmed (and never over media: `OriginalGuard`,
  `StillExporter` refuses existing files). There is no "replace original" any more; `SafeSaver.recoverLegacyReplaceJournals` only finishes what 0.7 left.
- Fast cut (passthrough) is only valid when nothing changes picture or sound; exact cut uses `AVAssetReader → AVAssetWriter`.

## 7. Conventions and gotchas

- **SwiftUI `@State`/`@StateObject` macros: `@State` does not compile here** (no SwiftUI macro plugin). Use `@StateObject private var x = Box<T>(initial)` (`Box` is defined in `InspectorText.swift`)
  for local view state, and `ObservableObject`s.
- **Big lists:** a SwiftUI `List` of thousands of mixed rows froze the app (`OutlineListCoordinator.diffRows`); the tree uses `ScrollView` + `LazyVStack`. `.contextMenu` content is built at *every*
  redraw: keep it cheap (resolve lists lazily inside button actions). `.focusable()` on a `ScrollView` swallows plain clicks. Nested `func` in a `ViewBuilder` is an error; move helpers to methods. Thumbnails in lazy rows need `.clipped()`.
- Use `onGeometryChange(... in: .named(space))`, not `.global` (title bar offsets). Closing the last window quits the app (tests set `quitWhenLastWindowCloses = false`).
- `BlendMode` is taken by SwiftUI: the layer enum is `LayerBlend`. A raw string literal containing `"#` needs `##"..."##`.
- Core code must stay Foundation-only; put anything needing AVFoundation/CoreImage in Media; put AppKit/SwiftUI in the app.
- Localise every user-visible string with `L("English text")` / `LF("… %@ …", args)`, then add the Vietnamese line to `Resources/vi.lproj/Localizable.strings`
  and run `check_localization.py`. Placeholders must match. Keep captions short and plain.
- Style: small value types, comments explain *why*, pure functions with tests. Keep selection/edit logic in Core so it can be tested without a window.
- Undo: every edit goes through `EditorSession.edit(label, coalesce:)` (one undo step; `coalesce` merges a slider drag; call `endCoalescing()` on release).
- Never use a force-quit or `kill -9` on the maintainer's running MacPlayer to "update" it; replace the bundle and ask them to relaunch.

## 8. Testing guidance

- Write Core tests for every model/math change (Swift Testing: `@Test`, `#expect`). Write Media tests that check **real pixels or samples** (see `ColorGradeTests`, `MaskTests`,
  `SoundFXTests`, `Support.swift` helpers `frame(_:at:)`, `Pixels`, `Fixtures.shared.source()` = 320×180 video with red/green/blue corner markers).
- Vision cannot be tested on synthetic pictures: tests replace `SubjectMasker.provider`. Audio effects are tested with generated tones (zero-crossing counts, RMS).
- Always run the whole suite before a release. **Never hand `CGContext(data: &array, …)` an array pointer and draw later**: the pointer is only valid during that call, and drawing afterwards wrote over freed memory — the Media test process then died at random (SIGBUS inside Metal/ImageIO/autorelease; 0.11–0.13, wrongly blamed on the system at first, fixed in 0.14). Use `CGContext(data: nil, …)` and read `ctx.data` (see `rgbaBytes` in `CanvasElementTests.swift`). **Known flaky:** `StabilizerTests.anExportedVideoIsSteadierThanTheOneItCameFrom` fails about half of the runs on the maintainer's machine, also before the
  0.4.0–0.7.0 work (verified on the older commit); do not "fix" other code for it.
- `Scripts/crash_test.py` modes: `copy`, `batch`, `autosave` (kill while the project is written over and over: the file must always decode).
- The in-app self-test (`--selftest`) had 2 failing checks on the current macOS 27 setup even before the 0.4–0.7 work (window size kept through photo slideshow; a duplicate-shortcut check that sees the
  system's "Emoji & Symbols"/"Enter Full Screen" items). Injected mouse events in the self-test are flaky; the click flows run only with `MACPLAYER_TREE_SPEED_ONLY=1`.
- Never run tests against the maintainer's real media except through the read-only paths documented in `docs/kiem-thu-video-that.md`.

## 9. How to add a feature (checklist)

1. State a short plan; read the neighbouring code (use the table above; `codegraph_*` MCP tools may be available, but grep/read works).
2. **Core**: value types + math + `Codable` compatibility + tests.
3. **Media**: render in `RecipeCompositor`/renderer (both preview and export), heavy work cached; tests with real pixels/samples; include it in `needsReencode`/`previewNeeded`.
4. **App**: an inspector card (reuse `ToolCard`, `SliderRow`, `PanelButton`, `EasingMenu`, `MaskControls`…), editing through `session.edit`/`editColor`/`updateOverlay`/…; add the tab to `InspectorTab` if new.
5. Strings → Vietnamese; `check_localization.py` clean. Screenshot the UI with `--snapshot` and look at it.
6. Docs: `README.md` section, `docs/bao-cao-ban-giao.md` (what was done and what was *not* verified), this file.
7. Version bump + release + install (rule 5 above). Commit and push only when the maintainer asks.

## 10. Known limits and ideas not done

Not done / not verified (0.16): WMA sounds (macOS does not play them); animated WebP cannot be *written* (saved as GIF/APNG instead);
a sound's cover is fixed at 16:9 1920×1080; real songs with embedded artwork (the maintainer's have none; artwork tested with ffmpeg-made
MP3s); listening by ear. Earlier: links on real internet servers and CDNs (tested only against a local test server, incl. HLS VOD/live made by ffmpeg); links
dragged onto a window (only pasting); keyframes for colour and crop; Intel Macs; other players reading fast-cut files; real VoiceOver/Reduce Motion audit; Vision on real people (only stubbed in tests);
UI flows with a real mouse; notarization and Developer ID (needs a paid account: never fake it); tags/collections for the library; custom shortcuts;
undo for playlist operations. HDR video: colour changes apply to the stored HDR values without tone mapping (the UI warns). Voice-effect copies are made when an effect is chosen
(not live while a slider moves).
