# Time-Lapse

A small macOS app that takes a time-lapse with your Mac's camera and stitches it into an MP4.

- Live camera preview, with a picker for built-in, external and Continuity cameras
- Capture a frame every N seconds; stop manually, after a duration, or after a frame count
- Frames are saved as JPEGs in `~/Movies/Time-Lapse/<date time>/`, so nothing is lost if you quit
- Built-in stitching to H.264 MP4 at 12/24/25/30/60 fps, plus re-export of any folder of images
- Keeps the Mac from idle-sleeping while recording

Requires macOS 13 Ventura or later. Runs natively on Apple Silicon and Intel.

## Install

1. Download `Time-Lapse-<version>.dmg` from the repo's **Releases** page, or from the latest
   **Actions → Build DMG** run (artifact `Time-Lapse-dmg`, which arrives zipped).
2. Open the DMG and drag **Time-Lapse** to **Applications**.
3. The app is not notarized by Apple, so the first launch is blocked:
   - macOS 15 and later: open it once, click **Done**, then go to **System Settings → Privacy & Security**
     and click **Open Anyway**.
   - macOS 13–14: right-click the app → **Open** → **Open**.
   - Or from Terminal: `xattr -dr com.apple.quarantine /Applications/Time-Lapse.app`
4. Allow camera access when asked.

## Use

1. Pick the camera, the interval and when to stop. The sidebar shows how long the resulting video will be.
2. Press **Start Time-Lapse** (⌘↩). Press **Stop** whenever you like.
3. Press **Export MP4…** and pick where to save. The finished file is shown in Finder.

To make a video from an older session, or from any folder of JPEG/PNG/HEIC images, use
**Export Any Frames Folder…** (⇧⌘E). Frames are ordered by filename.

Notes for long captures: plug in the charger. Closing the lid sleeps the Mac and pauses capture,
unless an external display is connected. The display may sleep; capture keeps going.

## Build from source

On a Mac with Xcode or the Command Line Tools:

```bash
./scripts/build_app.sh
```

This produces `build/Time-Lapse.app` and `build/Time-Lapse-1.0.0.dmg`. For development, `swift run` also works.

Pushing a tag such as `v1.0.0` makes GitHub Actions build the DMG and attach it to a release.
