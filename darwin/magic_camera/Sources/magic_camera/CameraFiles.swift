import Foundation

/// The files of this package in the cache directory of the app. A movie is written
/// aside and moved when it is whole, so that what a crash left can be told apart.
struct CameraFiles {
  private let directory: URL

  init() {
    // A Mac app outside the sandbox shares its cache directory with every other app.
    directory = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0]
      .appendingPathComponent(Bundle.main.bundleIdentifier ?? "app")
      .appendingPathComponent("magic_camera")
  }

  var models: URL { directory.appendingPathComponent("models") }

  private var unfinished: URL { directory.appendingPathComponent("unfinished") }

  func newPhoto() throws -> URL { try new("jpg", in: directory) }

  func newMovie() throws -> URL { try new("mp4", in: unfinished) }

  func keep(_ movie: URL) throws -> URL {
    let kept = directory.appendingPathComponent(movie.lastPathComponent)
    try FileManager.default.moveItem(at: movie, to: kept)
    return kept
  }

  func deleteUnfinished() throws {
    guard FileManager.default.fileExists(atPath: unfinished.path) else { return }
    try FileManager.default.removeItem(at: unfinished)
  }

  private func new(_ type: String, in directory: URL) throws -> URL {
    try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    return directory.appendingPathComponent("\(UUID().uuidString).\(type)")
  }
}
