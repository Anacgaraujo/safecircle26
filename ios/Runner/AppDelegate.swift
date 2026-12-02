import CoreLocation
import Flutter
import UIKit
import UserNotifications

// SafeCircle keeps the classic (non-scene) app lifecycle on purpose:
// flutter_contacts reads the app delegate's window when it registers and
// crashes on launch under the UIScene lifecycle. Don't migrate this file
// until every plugin supports UIScene.
@main
@objc class AppDelegate: FlutterAppDelegate {
  // Created at every launch, including the background relaunches iOS does
  // when the phone crosses a monitored place, so those crossings land here.
  private let placeRegions = PlaceRegions()

  override func application(
    _ application: UIApplication,
    didFinishLaunchingWithOptions launchOptions: [UIApplication.LaunchOptionsKey: Any]?
  ) -> Bool {
    // Taps on the app's own (local) notifications reach Flutter through this.
    UNUserNotificationCenter.current().delegate = self
    GeneratedPluginRegistrant.register(with: self)
    if let registrar = registrar(forPlugin: "SafeCirclePlaceRegions") {
      placeRegions.attach(registrar.messenger())
    }
    return super.application(application, didFinishLaunchingWithOptions: launchOptions)
  }
}

/// Arrive/leave alerts for saved places through iOS region monitoring.
///
/// Unlike the in-app position stream, iOS watches these regions itself and
/// relaunches the app in the background on a crossing, even after it was
/// closed. Needs "Always" location permission. Crossings are queued in
/// UserDefaults until Dart (lib/features/places/application/place_regions.dart)
/// takes them and writes the activity event that pushes the circle.
final class PlaceRegions: NSObject, CLLocationManagerDelegate {
  private static let prefix = "place:"
  private static let queueKey = "safecircle.placeCrossings"
  /// iOS monitors at most 20 regions per app.
  private static let maxRegions = 20
  /// Smaller regions fire late or not at all.
  private static let minRadius = 100.0

  private let manager = CLLocationManager()
  private var channel: FlutterMethodChannel?
  /// The places Dart last asked for, applied once "Always" is granted.
  private var wanted: [[String: Any]] = []
  /// Nothing is changed until Dart has said what to watch: on a relaunch iOS
  /// reports the authorization before Dart has loaded the places.
  private var synced = false
  private var backgroundTask: UIBackgroundTaskIdentifier = .invalid

  override init() {
    super.init()
    manager.delegate = self
  }

  func attach(_ messenger: FlutterBinaryMessenger) {
    let channel = FlutterMethodChannel(name: "safecircle/place_regions", binaryMessenger: messenger)
    channel.setMethodCallHandler { [weak self] call, result in
      guard let self = self else { return result(nil) }
      switch call.method {
      case "sync":
        let args = call.arguments as? [String: Any]
        self.wanted = (args?["places"] as? [[String: Any]]) ?? []
        self.synced = true
        result(self.apply())
      case "takeCrossings":
        result(self.takeCrossings())
      case "finished":
        self.endBackgroundTask()
        result(nil)
      default:
        result(FlutterMethodNotImplemented)
      }
    }
    self.channel = channel
  }

  private var hasAlways: Bool { manager.authorizationStatus == .authorizedAlways }

  /// Monitors the wanted places. Returns whether iOS is watching them.
  private func apply() -> Bool {
    guard CLLocationManager.isMonitoringAvailable(for: CLCircularRegion.self) else { return false }
    if !hasAlways {
      stopAll()
      // iOS shows this upgrade prompt once, and only while the app is open.
      if manager.authorizationStatus == .authorizedWhenInUse, !wanted.isEmpty,
         UIApplication.shared.applicationState == .active {
        manager.requestAlwaysAuthorization()
      }
      return false
    }

    var next: [String: CLCircularRegion] = [:]
    for p in wanted.prefix(Self.maxRegions) {
      guard let id = p["id"] as? String,
            let lat = (p["lat"] as? NSNumber)?.doubleValue,
            let lng = (p["lng"] as? NSNumber)?.doubleValue,
            let radius = (p["radius"] as? NSNumber)?.doubleValue else { continue }
      let r = CLCircularRegion(
        center: CLLocationCoordinate2D(latitude: lat, longitude: lng),
        radius: min(max(radius, Self.minRadius), manager.maximumRegionMonitoringDistance),
        identifier: Self.prefix + id)
      r.notifyOnEntry = (p["arrive"] as? Bool) ?? true
      r.notifyOnExit = (p["leave"] as? Bool) ?? true
      next[r.identifier] = r
    }

    for case let r as CLCircularRegion in manager.monitoredRegions where r.identifier.hasPrefix(Self.prefix) {
      if let n = next[r.identifier], Self.same(r, n) {
        next.removeValue(forKey: r.identifier)  // Already watched as is.
      } else {
        manager.stopMonitoring(for: r)
      }
    }
    for r in next.values { manager.startMonitoring(for: r) }
    return true
  }

  private static func same(_ a: CLCircularRegion, _ b: CLCircularRegion) -> Bool {
    abs(a.center.latitude - b.center.latitude) < 1e-6
      && abs(a.center.longitude - b.center.longitude) < 1e-6
      && abs(a.radius - b.radius) < 0.5
      && a.notifyOnEntry == b.notifyOnEntry
      && a.notifyOnExit == b.notifyOnExit
  }

  private func stopAll() {
    for r in manager.monitoredRegions where r.identifier.hasPrefix(Self.prefix) {
      manager.stopMonitoring(for: r)
    }
  }

  private func takeCrossings() -> [[String: Any]] {
    let d = UserDefaults.standard
    let queued = (d.array(forKey: Self.queueKey) as? [[String: Any]]) ?? []
    d.removeObject(forKey: Self.queueKey)
    return queued
  }

  private func record(_ region: CLRegion, inside: Bool) {
    guard region.identifier.hasPrefix(Self.prefix) else { return }
    let id = String(region.identifier.dropFirst(Self.prefix.count))
    let d = UserDefaults.standard
    var queued = (d.array(forKey: Self.queueKey) as? [[String: Any]]) ?? []
    queued.append([
      "id": id,
      "inside": inside,
      "atMillis": Int(Date().timeIntervalSince1970 * 1000),
    ])
    d.set(Array(queued.suffix(50)), forKey: Self.queueKey)

    // Time for Dart to start (on a relaunch) and write the event.
    if backgroundTask == .invalid {
      backgroundTask = UIApplication.shared.beginBackgroundTask(withName: "placeCrossing") { [weak self] in
        self?.endBackgroundTask()
      }
    }
    channel?.invokeMethod("crossed", arguments: nil)
  }

  private func endBackgroundTask() {
    guard backgroundTask != .invalid else { return }
    UIApplication.shared.endBackgroundTask(backgroundTask)
    backgroundTask = .invalid
  }

  func locationManager(_ manager: CLLocationManager, didEnterRegion region: CLRegion) {
    record(region, inside: true)
  }

  func locationManager(_ manager: CLLocationManager, didExitRegion region: CLRegion) {
    record(region, inside: false)
  }

  func locationManager(_ manager: CLLocationManager, monitoringDidFailFor region: CLRegion?,
                       withError error: Error) {
    NSLog("[SafeCircle] region monitoring failed for \(region?.identifier ?? "?"): \(error)")
  }

  func locationManagerDidChangeAuthorization(_ manager: CLLocationManager) {
    guard synced else { return }
    let watching = apply()
    channel?.invokeMethod("authorizationChanged", arguments: watching)
  }
}
