import Foundation

// What is remembered of analysed frames, and how a new one links to them. FrameMemory.kt does
// the same.

/// How one frame links to earlier ones, as the channel carries it.
struct FrameLinks {
  /// Never used twice in the process.
  let frame: Int

  /// Whether it is kept to find things again.
  let isKey: Bool

  /// From an earlier frame to this one, four numbers a point; the most points first within the
  /// last frames and within the key frames.
  let links: [(frame: Int, points: [Float])]

  /// The key frame that was let go of for this one, nil for none.
  let dropped: Int?
}

/// The last frames, the key frames and the pinned ones of one detector that follows.
final class FrameMemory {
  private struct Kept {
    let frame: Int
    let features: Features
  }

  private static let recentFrames = 3
  private static let keyEvery = 3
  private static let mostKeys = 60

  private static let nearKeys = 6

  /// A link with fewer points says nothing.
  private static let leastPoints = 10

  /// The coarse vote that picks which key frames are matched in full.
  private static let voteQueries = 120
  private static let voteTrains = 300
  private static let leastVotes = 3
  private static let mostCandidates = 7

  private static let numbers = NSLock()
  private static var lastNumber = 0

  private let lock = NSLock()
  private var recent: [Kept] = []

  /// With the vote of each with the one before it.
  private var keys: [(kept: Kept, shared: Int)] = []
  private var pinned: [Int: Kept] = [:]
  private var added = 0

  var keyCount: Int {
    lock.lock()
    defer { lock.unlock() }
    return keys.count
  }

  private static func next() -> Int {
    numbers.lock()
    defer { numbers.unlock() }
    lastNumber += 1
    return lastNumber
  }

  /// Keeps these frames as long as they are named, and links every new frame to them.
  func pin(_ frames: [Int]) {
    lock.lock()
    defer { lock.unlock() }
    var next: [Int: Kept] = [:]
    for frame in frames {
      next[frame] =
        pinned[frame] ?? recent.first { $0.frame == frame }
        ?? keys.first { $0.kept.frame == frame }?.kept
    }
    pinned = next
  }

  /// Links the frame with `features`, whose grey copy is `width` by `height`, and remembers it.
  func add(_ features: Features, width: Int, height: Int) -> FrameLinks {
    lock.lock()
    defer { lock.unlock() }
    let new = Kept(frame: Self.next(), features: features)
    let isKey = added % Self.keyEvery == 0
    added += 1

    func link(_ from: Kept) -> (frame: Int, points: [Float]) {
      // A small mark has few of the points, so a pinned frame's link leaves none out.
      let points = Linking.link(
        from.features, features, width: Double(width), height: Double(height),
        most: pinned[from.frame] == nil ? Linking.mostPoints : Int.max)
      return (from.frame, points)
    }
    func isUseful(_ link: (frame: Int, points: [Float])) -> Bool {
      link.points.count >= 4 * Self.leastPoints
    }

    // 1. To the frames before.
    let before = recent.reversed().map(link)
    var links = before.filter(isUseful)
    var done = Set(recent.map { $0.frame })

    // 2. To the key frames that a few strong corners vote for.
    let candidates = keys.filter { !done.contains($0.kept.frame) }
      .map { (kept: $0.kept, votes: Self.vote(features, $0.kept.features)) }
      .filter { $0.votes >= Self.leastVotes }
      .sorted { $0.votes > $1.votes }
      .prefix(Self.mostCandidates)
    let keyFrames = Set(keys.map { $0.kept.frame })
    let near = (before.filter { keyFrames.contains($0.frame) } + candidates.map { link($0.kept) })
      .filter(isUseful)
      .sorted {
        min($0.points.count, 4 * Linking.mostPoints) > min($1.points.count, 4 * Linking.mostPoints)
      }
      .prefix(Self.nearKeys)
    links += near.filter { !done.contains($0.frame) }
    done.formUnion(near.map { $0.frame })

    // 3. To the pinned ones, whatever they share.
    links += pinned.values.filter { !done.contains($0.frame) }
      .sorted { $0.frame < $1.frame }
      .map(link)
      .filter(isUseful)

    recent.append(new)
    if recent.count > Self.recentFrames { recent.removeFirst() }
    let dropped = isKey ? keep(new) : nil

    return FrameLinks(frame: new.frame, isKey: isKey, links: links, dropped: dropped)
  }

  private static func vote(_ now: Features, _ key: Features) -> Int {
    Linking.matches(key, now, queries: voteQueries, trains: voteTrains).count
  }

  /// Keeps `new` as a key frame, and answers the one that had to go for it.
  private func keep(_ new: Kept) -> Int? {
    let shared = keys.last.map { Self.vote(new.features, $0.kept.features) } ?? 0
    keys.append((new, shared))
    if keys.count <= Self.mostKeys { return nil }

    // The one that shows most of what its two neighbours show is missed least.
    var drop = 1
    for i in 2..<keys.count - 1
    where keys[i].shared + keys[i + 1].shared > keys[drop].shared + keys[drop + 1].shared {
      drop = i
    }
    let dropped = keys.remove(at: drop).kept.frame
    keys[drop].shared = Self.vote(keys[drop].kept.features, keys[drop - 1].kept.features)

    return dropped
  }
}

/// The memories by the number Dart gave them. They outlive an opening, so that a session that
/// resumes finds what it saw before.
final class FrameMemories {
  static let shared = FrameMemories()

  /// The oldest goes beyond this many.
  private static let most = 4

  private let lock = NSLock()
  private var all: [(key: Int, memory: FrameMemory)] = []

  func memory(for key: Int) -> FrameMemory {
    lock.lock()
    defer { lock.unlock() }
    let memory: FrameMemory
    if let at = all.firstIndex(where: { $0.key == key }) {
      memory = all.remove(at: at).memory
    } else {
      memory = FrameMemory()
    }
    all.append((key, memory))
    if all.count > Self.most { all.removeFirst() }
    return memory
  }

  func clear() {
    lock.lock()
    defer { lock.unlock() }
    all = []
  }
}
