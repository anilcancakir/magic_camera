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

  /// Blocks until the model is ready, the first time for as long as it compiles. `source` is an
  /// `.mlmodel`, or a `.mlpackage` in a `.tar`.
  func model(at source: URL, units: MLComputeUnits = .all) throws -> MLModel {
    let configuration = MLModelConfiguration()
    configuration.computeUnits = units
    lock.lock()
    defer { lock.unlock() }

    let digest = SHA256.hash(data: try Data(contentsOf: source, options: .mappedIfSafe))
    let name = digest.map { String(format: "%02x", $0) }.joined()
    let compiled = directory.appendingPathComponent("\(name).mlmodelc")

    // One that does not load was cut short, or compiled by a system before an update.
    if FileManager.default.fileExists(atPath: compiled.path) {
      if let model = try? MLModel(contentsOf: compiled, configuration: configuration) {
        return model
      }
      try FileManager.default.removeItem(at: compiled)
    }

    let temporary = try compile(source)
    try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    try FileManager.default.moveItem(at: temporary, to: compiled)
    return try MLModel(contentsOf: compiled, configuration: configuration)
  }

  private func compile(_ source: URL) throws -> URL {
    guard source.pathExtension == "tar" else { return try MLModel.compileModel(at: source) }

    let unpacked = FileManager.default.temporaryDirectory
      .appendingPathComponent("magic_camera-\(UUID().uuidString)")
    defer { try? FileManager.default.removeItem(at: unpacked) }
    try Tar.unpack(try Data(contentsOf: source, options: .mappedIfSafe), into: unpacked)

    // The archive holds the package's folder, whose ending Core ML knows it by.
    // macOS `tar` may add a hidden `._` twin of the folder.
    let folders = try FileManager.default.contentsOfDirectory(
      at: unpacked, includingPropertiesForKeys: nil, options: .skipsHiddenFiles)
    guard let package = folders.first(where: { $0.pathExtension == "mlpackage" }) else {
      throw ArchiveError(message: "The archive holds no .mlpackage folder.")
    }
    return try MLModel.compileModel(at: package)
  }
}
