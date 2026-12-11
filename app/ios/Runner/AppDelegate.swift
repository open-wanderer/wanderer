import Flutter
import Network
import UIKit

@main
@objc class AppDelegate: FlutterAppDelegate, FlutterImplicitEngineDelegate {
  private var networkState: NetworkStateChannel?

  override func application(
    _ application: UIApplication,
    didFinishLaunchingWithOptions launchOptions: [UIApplication.LaunchOptionsKey: Any]?
  ) -> Bool {
    return super.application(application, didFinishLaunchingWithOptions: launchOptions)
  }

  func didInitializeImplicitFlutterEngine(_ engineBridge: FlutterImplicitEngineBridge) {
    GeneratedPluginRegistrant.register(with: engineBridge.pluginRegistry)
    networkState = NetworkStateChannel(
      messenger: engineBridge.applicationRegistrar.messenger())
  }
}

final class NetworkStateChannel: NSObject, FlutterStreamHandler {
  private let monitor = NWPathMonitor()
  private var sink: FlutterEventSink?

  init(messenger: FlutterBinaryMessenger) {
    super.init()
    FlutterEventChannel(
      name: "com.openwanderer.wanderer/network_state", binaryMessenger: messenger
    ).setStreamHandler(self)
    monitor.pathUpdateHandler = { [weak self] path in
      self?.sink?(Self.describe(path))
    }
    monitor.start(queue: .main)
  }

  func onListen(withArguments arguments: Any?, eventSink events: @escaping FlutterEventSink)
    -> FlutterError?
  {
    sink = events
    events(Self.describe(monitor.currentPath))
    return nil
  }

  func onCancel(withArguments arguments: Any?) -> FlutterError? {
    sink = nil
    return nil
  }

  private static func describe(_ path: NWPath) -> [String: Any] {
    guard path.status == .satisfied else {
      return ["network": "", "unmeteredWifi": false]
    }
    let unmeteredWifi =
      !path.isExpensive && !path.isConstrained
      && (path.usesInterfaceType(.wifi) || path.usesInterfaceType(.wiredEthernet))
    return [
      "network": path.availableInterfaces.first?.name ?? "unknown",
      "unmeteredWifi": unmeteredWifi,
    ]
  }
}
