<p align="center"><img src="docs/icon.png" width="160" alt="FaceUnlock"></p>

<h1 align="center">FaceUnlock</h1>

<p align="center">
  Unlock your Mac with your face using the built-in camera — just like Face ID on iPhone.<br>
  Everything runs locally: face images are never saved and nothing leaves your Mac.
</p>

<p align="center">
  <a href="https://github.com/lieolon/face_unloc/releases/latest"><img alt="Release" src="https://img.shields.io/github/v/release/lieolon/face_unloc?label=download&color=4B5BE8"></a>
  <img alt="macOS 15+" src="https://img.shields.io/badge/macOS-15%2B-111?logo=apple">
  <img alt="Swift" src="https://img.shields.io/badge/Swift-6-F05138?logo=swift&logoColor=white">
  <a href="https://github.com/lieolon/face_unloc/actions/workflows/ci.yml"><img alt="CI" src="https://github.com/lieolon/face_unloc/actions/workflows/ci.yml/badge.svg"></a>
  <a href="LICENSE"><img alt="License: MIT" src="https://img.shields.io/badge/license-MIT-10C2C8"></a>
</p>

<p align="center"><b>English</b> · <a href="README.ru.md">Русский</a></p>

> ⚠️ This is a convenience, not Touch ID-level security. A regular 2D camera can't see depth, so a
> high-quality video of your face or a mask could in theory fool it. You still need your password
> for FileVault and for the first login after a restart.

## Quick start

1. Download `FaceUnlock-<version>.dmg` from [Releases](https://github.com/lieolon/face_unloc/releases/latest)
   and drag the app to Applications.
2. The app is not notarized by Apple, so on first launch open System Settings → Privacy & Security
   and click "Open Anyway".
3. Complete the steps on the Readiness tab, add your face and check it on the Test tab.

Or install with [Homebrew](https://brew.sh):

```bash
brew tap lieolon/tap
```

```bash
brew trust lieolon/tap
```

```bash
brew install --cask lieolon/tap/faceunlock
```

Homebrew 7+ requires `brew trust` for any non-official tap. Updates: `brew upgrade --cask faceunlock`.
The "Open Anyway" step on first launch still applies.

The interface is available in English and Russian: it follows the system language and can be changed
on the Settings tab.

Details: [docs/INSTALL.md](docs/INSTALL.md). You need a Mac with macOS 15 or later and a camera
(tested on Apple Silicon; for Mac mini and Mac Studio see [Camera](#camera)).

## How it works

1. When the screen locks, the menu bar agent turns on the built-in camera. USB cameras, Continuity
   Camera and virtual cameras are rejected by default.
2. Vision finds the face and 5 landmarks. The face is aligned to the ArcFace reference with a
   similarity transform and cropped to 112×112.
3. A CoreML model turns the face into a feature vector, which is compared with the enrolled templates
   by cosine similarity.
4. The decision is never based on a single frame: **K of N frames** must match the same person, with
   no ambiguity between people, and the liveness check must pass. Liveness covers frozen-frame
   detection, subtle face movement, blinking (optional) and a PAD model (optional).
5. Before typing the password the agent checks:
   - that the focused element is a secure text field of the Apple-signed `loginwindow` process
     (verified with `SecCodeCheckValidity`);
   - that the field is empty;
   - that no modifier keys are held and the user isn't typing.

   Only then is the password read from the Keychain and typed character by character as Unicode
   events, followed by Return.
6. After a manual lock while you're still at the Mac, unlocking starts only after you step away (no
   face for 1.5 s) and come back, or press any key. Waking from sleep or the screensaver unlocks
   right away.
7. After 5 failed attempts (configurable) face unlock is disabled until you log in manually. You can
   also require the password every N hours.

## Building from source

### 1. Build

```bash
scripts/build_app.sh --install
```

The script signs the app with the first "Apple Development" identity it finds. A **stable** signature
matters: Keychain items and system permissions are tied to the app's signature. With ad-hoc signing
macOS asks for access again after every rebuild, and you can't see that prompt on the lock screen.

### 2. Recognition model (required)

Model weights are not in the repository because of their licenses. Example with ArcFace R50 from
InsightFace (the weights are licensed for non-commercial use only):

```bash
python3.12 -m venv .venv && source .venv/bin/activate
```

```bash
pip install "torch==2.7.0" onnx onnx2torch coremltools numpy pillow
```

```bash
curl -L -o /tmp/buffalo_l.zip https://github.com/deepinsight/insightface/releases/download/v0.7/buffalo_l.zip
```

```bash
unzip -o /tmp/buffalo_l.zip w600k_r50.onnx -d /tmp/buffalo_l
```

```bash
python3 Tools/convert_model.py --onnx /tmp/buffalo_l/w600k_r50.onnx
```

The model is saved to `~/Library/Application Support/FaceUnlock/Models/FaceEmbedder.mlpackage`.
Any CoreML model with that name works if its input is an aligned 112×112 face and its output is a
feature vector.

An anti-spoofing (PAD) model is optional. If you have one, put it next to it as
`AntiSpoof.mlpackage`. The threshold and the "live" class index are set in Settings.

### 3. Setup in "FaceUnlock → Settings…"

1. **Readiness** tab: grant camera and Accessibility access, save your login password (it is verified
   with OpenDirectory before saving) and turn on launch at login.
2. **Faces** tab: "Add face", then slowly turn your head straight, left, right, up and down. You can
   add a second look (for example, with glasses) separately.
3. **Test** tab: shows the similarity to each face, eye state, motion and the final decision. Use it
   to pick the **similarity threshold** on the Settings tab: it should be clearly above what other
   faces score and below what your face scores.
4. Lock your Mac (Ctrl+Cmd+Q), step away and come back, or close and reopen the lid.

### 4. DMG installer

```bash
scripts/build_app.sh --universal --with-model --dmg
```

Builds `build/FaceUnlock-<version>.dmg` with the model bundled (taken from
`~/Library/Application Support/FaceUnlock/Models/`, see step 2). The styled DMG with background and
icon layout needs `dmgbuild` (`pip install dmgbuild`); without it a plain DMG is built. The icon and
background are redrawn by `swift scripts/make_art.swift`.

## Model check (ArcFace R50, 2026-12-05)

Conversion: CoreML (FP16) vs PyTorch — cosine 0.997. The embedding from the Swift code matches the
PyTorch reference on the same image, so channel order and normalization are correct.

Recognition on public photos from the `ageitgey/face_recognition` examples (`FaceUnlock --compare`):

| Pair | Similarity |
|---|---|
| Obama ↔ Obama, three different photos | 0.738 / 0.756 / 0.757 |
| Obama ↔ Biden | −0.062 / −0.044 / −0.044 |

The default threshold of 0.52 leaves a margin on both sides. With a live camera it's best to fine-tune
it on the Test tab.

Diagnostics:

```bash
/Applications/FaceUnlock.app/Contents/MacOS/FaceUnlock --compare a.jpg b.jpg
```

Finds and aligns faces in the photos and prints pairwise similarity.

```bash
open -n /Applications/FaceUnlock.app --args --camera-check /tmp/fu-check
```

Enrolls your face into a temporary template for ≈12 s, recognizes for ≈12 s and writes a report to
`/tmp/fu-check/report.txt`.

## Camera

1. The Mac's built-in camera is used first.
2. If there is none, the Apple Studio Display camera is used.
3. Otherwise turn on **"Allow external cameras"**: a USB webcam or an iPhone via Continuity Camera
   will then work.

**Mac mini and Mac Studio** have no built-in camera, so they need option 3. Note that virtual
cameras (OBS and the like) also look "external", so this mode is less secure.

## CLI

```bash
/Applications/FaceUnlock.app/Contents/MacOS/FaceUnlock --status
```

Other flags: `--reset-lockout`, `--forget-password`, `--forget-faces`, `--compare`, `--embed`, `--camera-check`, `--snapshot`, `--help`.
Set `FACEUNLOCK_LANG=en` or `ru` to force the interface language.

## Data

`~/Library/Application Support/FaceUnlock/` (directory 0700, files 0600):

| File | Contents |
|---|---|
| `settings.json` | Settings |
| `state.json` | Failed-attempt counter, lockout, time of the last manual login |
| `templates.enc` | Face vectors encrypted with AES-256-GCM. The key is kept in the Keychain |
| `events.jsonl` | Event log without passwords, images or vectors |
| `Models/` | CoreML models |

The Keychain holds service `com.lielon.FaceUnlock` with accounts `login-password` and `template-key`,
both `ThisDeviceOnly` and not synced to iCloud. Face images are never written to disk, and the app
never makes network connections.

## Development

```bash
swift test
```

The tests cover the core (`Sources/FaceUnlockCore`): face alignment, cosine similarity, blinks and
frozen frames, quorum and ambiguity, lockout policy, template encryption.

```
Sources/FaceUnlockCore/   logic without system frameworks (tested)
  FaceMath.swift          similarity transform to the ArcFace reference, vector math
  Liveness.swift          eye openness and blinks, subtle motion and frozen frames
  AuthEngine.swift        per-frame decision: K-of-N quorum, ambiguity, liveness, PAD
  Policy.swift            post-lock gate, lockout after failures, periodic password
  Templates.swift         templates, AES-GCM, frame selection during enrollment
Sources/FaceUnlock/       the app
  SessionMonitor.swift    lock, screensaver, display sleep
  CameraFeed.swift        AVCapture, camera selection (built-in by default)
  FaceAnalyzer.swift      Vision, 5 landmarks, 112×112 alignment
  Embedder.swift          CoreML: input auto-detection, embedder and PAD
  UnlockAgent.swift       orchestration on the lock screen
  PasswordInjector.swift  AX and loginwindow signature checks, Unicode event typing
  SecretStore.swift       Keychain
  Localization.swift      English / Russian interface strings
  Models.swift, Views.swift, main.swift   UI (menu bar and SwiftUI) and CLI
```

## Limitations

- After a restart or logout the agent isn't running, so the first login always needs the password.
- There are no animations over the lock screen: that would need the private SkyLight API. A failed
  attempt plays a system sound.
- If you change your macOS password, update it on the Readiness tab. Otherwise the agent will keep
  typing the old password, and each such attempt counts as a failed login in macOS.

## License

Code: [MIT](LICENSE). The ArcFace R50 recognition model ([InsightFace](https://github.com/deepinsight/insightface))
bundled into release builds is not covered by this license: its weights may be used for
non-commercial purposes only. If you're building a commercial product, replace the model with your own.

Security: see [SECURITY.md](SECURITY.md). Version history: [CHANGELOG.md](CHANGELOG.md).
