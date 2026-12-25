import AVFoundation

/// Why something was not done, as the channel names it.
struct CameraError: Error {
  enum Code: String {
    case denied, noCamera, inUse, microphoneDenied, unsupported, interrupted, busy, failed
  }

  let code: Code

  /// For a log.
  let message: String

  init(_ code: Code, _ message: String) {
    self.code = code
    self.message = message
  }

  static let closed = CameraError(.interrupted, "The camera was closed.")

  /// What an error of the system means. Its own description could name a file of the
  /// person, so only the domain and the number go on.
  static func of(_ error: Error) -> CameraError {
    if let error = error as? CameraError { return error }
    if let error = error as? PictureError { return CameraError(.failed, error.message) }

    let cause = error as NSError
    let message = "\(cause.domain) \(cause.code)"
    switch (error as? AVError)?.code {
    case .deviceAlreadyUsedByAnotherSession, .deviceInUseByAnotherApplication:
      return CameraError(.inUse, message)
    case .applicationIsNotAuthorizedToUseDevice: return CameraError(.denied, message)
    default: return CameraError(.failed, message)
    }
  }
}

typealias Answer<Value> = (Result<Value, CameraError>) -> Void
