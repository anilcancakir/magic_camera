# Replay

Runs the package's linking and id rules over a movie, on a Mac, to see what the ids of an `ObjectDetector` with `follow: true` would have been.

The detections file holds the boxes of the frames, each as left, top, right, bottom (0 to 1 in the upright picture), score and class, at times in seconds:

```json
{"fps": 5, "at": [0.0, 0.2], "det": [[[0.1, 0.2, 0.3, 0.4, 0.9, 0]], []]}
```

From the root of the package, after `flutter pub get`:

```bash
S=darwin/magic_camera/Sources/magic_camera; swiftc -O -swift-version 5 $S/Signals.swift $S/Features.swift $S/Linking.swift $S/FrameMemory.swift tool/replay/main.swift -o /tmp/links && /tmp/links movie.mov detections.json links.json
dart tool/replay/replay.dart detections.json links.json ids.json plan.json
swiftc -O -swift-version 5 $S/Composer.swift $S/Geometry.swift $S/Picture.swift $S/RawFrame.swift $S/Pictures.swift $S/TextReading.swift tool/replay/pictures/main.swift -o /tmp/pictures && mkdir -p out && /tmp/pictures movie.mov plan.json out
```

`links.json` holds for each time how the frame links, its size, and under `sharpness` the detail of each box, as `boxSharpness` reads it.

`ids.json` holds `frames`, one list of `{"box", "id", "confirmed"}` for each time, with the ids as they stand at the end, and `joins`, the `[kept, gone]` pairs found on the way.

`plan.json` holds the regions to draw and the views of each id to read. The third program writes `region_<n>.jpg` for each region and `track_<id>.txt` for each id, with a line of view, confidence and text, divided by tabs, for every line it reads. `n` and the view are places in their lists of `plan.json`, from 0. It prints how long each region and each reading took. A number after the directory is the part of its width that a picture is squeezed to before it is read, 1 for not at all; without it the package decides.

The signals play no part: every frame with a link may begin an id.
