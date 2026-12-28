import Foundation

/// Why an archive was not unpacked.
struct ArchiveError: Error {
  let message: String
}

/// A plain, uncompressed ustar archive of files and folders, which is how a `.mlpackage` travels
/// as one asset.
enum Tar {
  private static let block = 512

  /// Writes what `archive` holds into `directory`. Refuses a link, an extension header and an
  /// entry that would land outside.
  static func unpack(_ archive: Data, into directory: URL) throws {
    let bytes = [UInt8](archive)
    var offset = 0
    while offset + block <= bytes.count {
      let header = bytes[offset..<offset + block]
      // Blocks of zeros end an archive.
      if header.allSatisfy({ $0 == 0 }) { return }
      guard text(header, 257, 5) == "ustar" else { throw ArchiveError(message: "No ustar archive.") }

      let size = try octal(text(header, 124, 12))
      let start = offset + block
      guard size <= bytes.count - start else { throw ArchiveError(message: "The archive is cut.") }

      let prefix = text(header, 345, 155)
      let name = prefix.isEmpty ? text(header, 0, 100) : "\(prefix)/\(text(header, 0, 100))"
      let target = try place(name, in: directory)
      switch header[header.startIndex + 156] {
      case UInt8(ascii: "5"):
        try FileManager.default.createDirectory(at: target, withIntermediateDirectories: true)
      case UInt8(ascii: "0"), 0:
        try FileManager.default.createDirectory(
          at: target.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data(bytes[start..<start + size]).write(to: target)
      default:
        throw ArchiveError(message: "The archive holds more than files and folders.")
      }
      offset = start + (size + block - 1) / block * block
    }
    throw ArchiveError(message: "The archive is cut.")
  }

  /// A field of a header, up to its first zero.
  private static func text(_ header: ArraySlice<UInt8>, _ at: Int, _ length: Int) -> String {
    let field = header.dropFirst(at).prefix(length).prefix { $0 != 0 }
    return String(decoding: field, as: UTF8.self)
  }

  private static func octal(_ field: String) throws -> Int {
    guard let size = Int(field.trimmingCharacters(in: .whitespaces), radix: 8), size >= 0 else {
      throw ArchiveError(message: "The archive has an entry without a size.")
    }
    return size
  }

  private static func place(_ name: String, in directory: URL) throws -> URL {
    let parts = name.split(separator: "/").filter { $0 != "." }
    guard !name.hasPrefix("/"), !parts.contains("..") else {
      throw ArchiveError(message: "An entry of the archive leaves its folder.")
    }
    return parts.reduce(directory) { $0.appendingPathComponent(String($1)) }
  }
}
