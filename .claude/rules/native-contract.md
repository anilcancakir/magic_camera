---
paths:
  - "android/**"
  - "darwin/**"
  - "lib/src/platform/**"
  - "lib/src/web/**"
  - "test/support/fake_camera_channel.dart"
---

# Native contract

One `MethodChannel`, `magic_camera`, both directions, standard codec. Dart decides rules (thresholds, enter and leave, windows, automatic capture, elapsed time); native opens a camera, analyses, writes files and reports. Every session message carries `id` (64 bit, issued by Dart), and native reports nothing about an id that is not the current one. All replies and reports on the platform main thread. Durations in ms.

Coordinates: normalised 0..1, origin top left, in the upright, unmirrored picture. `bounds` and `crop` are `{left, top, width, height}`. Dart mirrors for display.

| Dart to native | Arguments | Answer |
|----------------|-----------|--------|
| `reset` | none | null; first call of a Dart side, closes whatever is open, deletes unfinished recordings |
| `cameras` | none | list of `{id, name, lens: front/back/external}`; asks no permission |
| `device` | none | `{model, system, battery?}`, battery 0..1; asks no permission |
| `permission` | `{kind: camera/microphone, ask: bool}` | `granted`, `denied`, `undetermined` |
| `open` | `{id, cameraId?, lens, resolution: medium/high/max, detectors: [detector], video: bool, audio: bool, analysis: standard/fullHd/ultraHd, prepareText: bool, keepScreenOn: bool}` | `picture`, once the first frame is there. Asks for the camera permission itself. Closes an open session first. `video` announces that recording may follow |
| `close` | `{id}` | null, also for an id that is not current; the answer comes when the camera is released |
| `setDetectors` | `{id, detectors: [detector]}` | null; no restart; unchanged keys keep running |
| `pin` | `{id, follow, frames: [int]}` | null; the frame memory `follow` keeps these frames and links every new one to them, until its next `pin`. Needs no session |
| `keep` | `{follow, frame?, as?, crops: [{from, as, area, maxSide}], drop: [int]}` | bool; in this order: cut, drop, keep `frame` as picture `as`, free the raw frame. false when `as` is set and that frame is gone. Needs no session; sent for every linked follow result |
| `render` | `{picture, area, width, height, pad, quality, line, outlines: Int32List, plates: Int32List}` | JPEG bytes of `width` x `height + pad`, null for a picture that is not held |
| `readText` | `{picture, area, words: [String], languages: [String]}` | list of `{text, left, top, width, height, confidence}`, relative to `area`; null for a picture that is not held; error `missingLibrary`. One at a time, after detection and linking |
| `set` | `{id, torch?, zoom?, exposure?, focus: {x, y}?, focusLocked?}` | null; only the keys present change; error `unsupported` |
| `capture` | `{id, crop: {left, top, width, height}?, maxSide?, quality, flash: off/on/auto, mirror}` | `{path, width, height}`, an upright JPEG in the cache directory |
| `startRecording` | `{id, audio, maxDuration?}` | null once writing |
| `stopRecording` | `{id}` | `{path, width, height, duration}` |
| `read` | `{path?, bytes?, detectors: [detector]}` | list of `result` maps without `id`, or `{detector, reason}` for one that could not look; needs no session |

| Native to Dart | Arguments | Meaning |
|----------------|-----------|---------|
| `picture` | `{id, width, height, quarterTurns, mirrored, analysisWidth, analysisHeight}` | size or turn changed |
| `result` | `{id, detector, codes: [{value, format, bounds, corners: [x, y, ...]}]}` or `{id, detector, labels: [{label, index, confidence}]}` | one per analysed frame, empty lists included; labels under 0.05 are left out |
| `result` | `{id, detector, boxes: Float32List, scores: Float32List, indices: Int32List, took, unit: neural/graphics/processor, at, frame?, key?, dropped?, width?, height?, linked?, links?: [{frame, points: Float32List}]}` | kind `objects`: left, top, width, height per object in `boxes`, the surest first, none under 0.05 or overlapping a surer one by more than 0.7 (IoU); `took` in ms. The optional fields come with `follow`, see below |
| `result` | `{id, detector, sharpness, brightness, sideways, up, scale, confidence, gravity: [x, y, z]?, lensAngle?, frames, at}` | kind `signals`; `frames` counts the camera's frames since the opening |
| `heat` | `{id, heat: normal/light/serious/critical, headroom?}` | at the opening and every change (Android: also every 10 s from API 30); none under API 29 |
| `frame` | `{id, detector, bytes, width, height}` | upright JPEG, for kind `frames` |
| `detector` | `{id, detector, reason}` | why it does not run: `unsupportedPlatform`, `missingLibrary`, `modelFailed`, `pausedWhileRecording`; null when it runs again |
| `interrupted` | `{id, reason}` | `inUse`, `background`, `multitasking`, `disconnected`, `failed`; the camera is already closed. Comes after `recorded` when a recording ran |
| `resumable` | `{id}` | the cause of the last interruption is gone |
| `recorded` | `{id, path, width, height, duration, reason}` | a recording ended by itself: `maxDuration`, `interrupted`; `path` is null when no playable file was left |

- `at` is when the camera took the frame, in ms on the camera's own clock, the same for every detector.
- `follow` (an int from Dart, on an `objects` detector) names a frame memory, which outlives the session; the 4 used last are kept, `reset` drops all. For each analysed frame: a grey copy with a long side of 640, up to 600 corners with 256 bit descriptors, Hamming matching with ratio 0.78 and up to 3 homographies by RANSAC (`Features`, `Linking`, `FrameMemory`, the same constants in Swift and Kotlin). `frame` is never used twice in a process; `key` marks every third one, which is kept (at most 60); `dropped` names the key frame let go of for this one, and is absent or null otherwise. `links` go from the 3 frames before, the 6 key frames with the most points and every pinned frame to this one: x, y there and x, y here, at most 200 points (a pinned frame's link: every one, for a small mark), a link with fewer than 10 left out. `width` and `height` are of the upright picture at the grey copy's scale, `fullWidth` and `fullHeight` at the full frame's, `boxSharpness: Float32List` is the `SignalDetector` sharpness of each box alone, `area: {left, top, width, height}` (Android only) is the part of the upright picture that the held frame covers, the whole when absent, `linked` the time in ms.
- `detector`: `{key, kind: codes/labels/model/frames/objects/signals, every, formats?, asset?, maxSide?, quality?, follow?}`; `asset` is a Flutter asset key; `maxSide` is the grey copy's long side for `signals`. One that differs from a running one in `every` only keeps running (no reload). Formats: `qr, ean13, ean8, upcA, upcE, code128, code39, code93, itf, codabar, dataMatrix, pdf417, aztec`. Asked for `upcA`, native also looks for EAN-13 and reports the format it was given; Dart normalises.
- Pictures are kept by number for the whole process, as JPEG 90 with their turns, mirroring and the part of the upright picture they cover; `reset` drops them, `close` does not. One raw full-size frame is held, from a follow detector's frame until its `keep` or about 1 s; a follow frame offered meanwhile is dropped. `outlines` are l, t, r, b and `plates` x, y, dot, number, in pixels of the answer; how they are drawn is `tool/make_picture_fixtures.py`, pixel for pixel.
- `analysis` above `standard` falls back to the next smaller size the device gives beside the preview; `analysisWidth` and `analysisHeight` are what it became, upright.
- `picture`: `{textureId, width, height, quarterTurns, mirrored, cameraId, lens, analysisWidth, analysisHeight, abilities: {torch, flash, focusPoint, focusLock, video, minZoom, maxZoom, minExposure, maxExposure}}`. `minZoom` counts from the main lens (1) and is under 1 where an ultra-wide one is there. Width and height are upright; `quarterTurns` are the clockwise turns Dart gives the texture (0 on Apple); `mirrored`: the texture itself is mirrored.
- Errors: `denied`, `noCamera`, `inUse`, `microphoneDenied`, `unsupported`, `interrupted`, `busy`, `missingLibrary`, `failed`. The message is for a log and holds no personal data.
- Per detector one frame in flight; a frame that comes meanwhile is dropped, never queued; `every` is the minimum interval; the frame is released in every path; a result of a removed detector is dropped. The camera is closed when the engine detaches.
- Models: `.mlmodel` on Apple (compiled once, cached by content hash), `.tflite` on Android. A failed one answers `modelFailed`; the session goes on.
- Detection models (kind `objects`): also `.mlpackage.tar` (ustar) on Apple; input one RGB picture (Android float32 0..1, NCHW or NHWC), first output `1, N, 6+` as `x1, y1, x2, y2, score, class` in input pixels. Letterboxed with grey 114. Tried with one picture per unit (Apple all, cpuAndGPU, cpuOnly; Android graphics, processor); a later failure moves one unit on once.
- `read` ignores kinds `frames` and `signals`.
- The browser half has no channel and follows the same rules, except that it reports labels from 0.005 on: its default model spreads food over 45 classes that count together.

