#if os(iOS)
  import Flutter
#else
  import FlutterMacOS
#endif

/// Camera's half on iOS and macOS, on the `magic_camera` channel.
public final class MagicCameraPlugin: NSObject, FlutterPlugin {
  private let channel: FlutterMethodChannel

  private init(channel: FlutterMethodChannel) {
    self.channel = channel
  }

  public static func register(with registrar: FlutterPluginRegistrar) {
    #if os(iOS)
      let messenger = registrar.messenger()
    #else
      let messenger = registrar.messenger
    #endif
    let channel = FlutterMethodChannel(name: "magic_camera", binaryMessenger: messenger)
    let plugin = MagicCameraPlugin(channel: channel)
    registrar.addMethodCallDelegate(plugin, channel: channel)

    // Only a published plugin is told that its engine goes away.
    #if os(iOS)
      registrar.publish(plugin)
    #endif
  }

  // macOS tells no plugin that its engine goes away, so there is nothing to clear there.
  #if os(iOS)
    public func detachFromEngine(for registrar: FlutterPluginRegistrar) {
      channel.setMethodCallHandler(nil)
    }
  #endif

  public func handle(_ call: FlutterMethodCall, result: @escaping FlutterResult) {
    switch call.method {
    case "reset":
      result(nil)
    default:
      result(FlutterMethodNotImplemented)
    }
  }
}
