import CoreML
import CryptoKit
import Foundation

/// The compiled form of the app's own models, kept by the hash of what they were
/// compiled from: a new version of a model never meets the old compilation.
final class ModelStore {
  private let directory: URL
  private let lock = NSLock()

  init(directory: URL) {
    self.directory = directory
  }

  /// Blocks until the model is ready, the first time for as long as it compiles.
  func model(at source: URL) throws -> MLModel {
    lock.lock()
    defer { lock.unlock() }

    let digest = SHA256.hash(data: try Data(contentsOf: source, options: .mappedIfSafe))
    let name = digest.map { String(format: "%02x", $0) }.joined()
    let compiled = directory.appendingPathComponent("\(name).mlmodelc")

    // One that does not load was cut short, or compiled by a system before an update.
    if FileManager.default.fileExists(atPath: compiled.path) {
      if let model = try? MLModel(contentsOf: compiled) { return model }
      try FileManager.default.removeItem(at: compiled)
    }

    let temporary = try MLModel.compileModel(at: source)
    try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    try FileManager.default.moveItem(at: temporary, to: compiled)
    return try MLModel(contentsOf: compiled)
  }
}
