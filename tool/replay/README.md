# Replay

Runs the package's linking and id rules over a movie, on a Mac, to see what the ids of an `ObjectDetector` with `follow: true` would have been.

The detections file holds the boxes of the frames, each as left, top, right, bottom (0 to 1 in the upright picture), score and class, at times in seconds:

```json
{"fps": 5, "at": [0.0, 0.2], "det": [[[0.1, 0.2, 0.3, 0.4, 0.9, 0]], []]}
```

From the root of the package, after `flutter pub get`:

```bash
S=darwin/magic_camera/Sources/magic_camera; swiftc -O -swift-version 5 $S/Signals.swift $S/Features.swift $S/Linking.swift $S/FrameMemory.swift tool/replay/main.swift -o /tmp/links && /tmp/links movie.mov detections.json links.json
dart tool/replay/replay.dart detections.json links.json ids.json
```

`ids.json` holds `frames`, one list of `{"box", "id", "confirmed"}` for each time, with the ids as they stand at the end, and `joins`, the `[kept, gone]` pairs found on the way.

The signals play no part: every frame with a link may begin an id.
