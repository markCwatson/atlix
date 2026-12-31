import CoreLocation
import Flutter
import Foundation

/// Data the CarPlay screen shows, decoded from the snapshot JSON that
/// lib/services/car/car_bridge.dart sends (see docs/carplay-android-auto.md).
struct CarWaypoint {
  let id: String
  let name: String
  let type: String
  /// Waypoint type id (e.g. "coyote"); empty if the phone didn't send one.
  let typeId: String
  let coordinate: CLLocationCoordinate2D
  let colorHex: String
}

struct CarTarget {
  let id: String
  let name: String
  let coordinate: CLLocationCoordinate2D
  let isCamp: Bool
}

struct CarManeuverStep {
  let symbol: String
  let instruction: String
  let road: String
  let distance: Double
  let duration: Double
  let coordinate: CLLocationCoordinate2D
}

struct CarRouteData {
  let targetId: String
  let distance: Double
  let duration: Double
  let geometry: [CLLocationCoordinate2D]
  let maneuvers: [CarManeuverStep]
  let end: CLLocationCoordinate2D
  let offRoadMeters: Double
  /// Set when Flutter answered that no road route can be shown (offline, or
  /// no road within 5 km). Geometry is then empty and nothing is cached.
  let straightLineReason: String?

  init?(json: [String: Any]) {
    if json["straightLine"] as? Bool == true {
      targetId = json["targetId"] as? String ?? ""
      distance = 0
      duration = 0
      geometry = []
      maneuvers = []
      end = CLLocationCoordinate2D(latitude: 0, longitude: 0)
      offRoadMeters = 0
      straightLineReason = json["reason"] as? String ?? "No road route"
      return
    }
    straightLineReason = nil
    guard let geo = json["geometry"] as? [[Double]], !geo.isEmpty,
      let endLat = json["endLat"] as? Double, let endLon = json["endLon"] as? Double
    else { return nil }
    targetId = json["targetId"] as? String ?? ""
    distance = json["distanceMeters"] as? Double ?? 0
    duration = json["durationSeconds"] as? Double ?? 0
    geometry = geo.compactMap { $0.count >= 2 ? CLLocationCoordinate2D(latitude: $0[0], longitude: $0[1]) : nil }
    maneuvers = (json["maneuvers"] as? [[String: Any]] ?? []).map {
      CarManeuverStep(
        symbol: $0["symbol"] as? String ?? "straight",
        instruction: $0["instruction"] as? String ?? "",
        road: $0["road"] as? String ?? "",
        distance: $0["distanceMeters"] as? Double ?? 0,
        duration: $0["durationSeconds"] as? Double ?? 0,
        coordinate: CLLocationCoordinate2D(
          latitude: $0["lat"] as? Double ?? 0, longitude: $0["lon"] as? Double ?? 0))
    }
    end = CLLocationCoordinate2D(latitude: endLat, longitude: endLon)
    offRoadMeters = json["offRoadMeters"] as? Double ?? 0
  }
}

struct CarSnapshot {
  var waypoints: [CarWaypoint] = []
  var camp: CarTarget?
  /// "truck" or "camp" (the Back to Truck / Camp target kind).
  var campKind = "truck"
  var recordingStatus = "idle"
  var canStart = false
  var recordingTrack: [CLLocationCoordinate2D] = []
  var routes: [[CLLocationCoordinate2D]] = []
  var metric = true

  init() {}

  init(json: [String: Any]) {
    waypoints = (json["waypoints"] as? [[String: Any]] ?? []).compactMap {
      guard let id = $0["id"] as? String, let lat = $0["lat"] as? Double,
        let lon = $0["lon"] as? Double
      else { return nil }
      return CarWaypoint(
        id: id, name: $0["name"] as? String ?? "", type: $0["type"] as? String ?? "",
        typeId: $0["typeId"] as? String ?? "",
        coordinate: CLLocationCoordinate2D(latitude: lat, longitude: lon),
        colorHex: $0["color"] as? String ?? "#EF6C00")
    }
    if let c = json["camp"] as? [String: Any], let lat = c["lat"] as? Double,
      let lon = c["lon"] as? Double
    {
      camp = CarTarget(
        id: "__camp__", name: c["label"] as? String ?? "Back to Truck",
        coordinate: CLLocationCoordinate2D(latitude: lat, longitude: lon),
        isCamp: true)
      campKind = c["kind"] as? String ?? "truck"
    }
    if let r = json["recording"] as? [String: Any] {
      recordingStatus = r["status"] as? String ?? "idle"
      canStart = r["canStart"] as? Bool ?? false
      recordingTrack = Self.parsePoints(r["points"])
    }
    routes = (json["routes"] as? [[String: Any]] ?? []).map { r in
      (r["points"] as? [[Double]] ?? []).compactMap {
        $0.count >= 2 ? CLLocationCoordinate2D(latitude: $0[0], longitude: $0[1]) : nil
      }
    }
    metric = json["metric"] as? Bool ?? true
  }

  /// Applies a "recording" message (status and track update during recording).
  mutating func applyRecording(_ r: [String: Any]) {
    recordingStatus = r["status"] as? String ?? recordingStatus
    canStart = r["canStart"] as? Bool ?? canStart
    if let pts = r["points"] {
      recordingTrack = Self.parsePoints(pts)
    }
  }

  private static func parsePoints(_ raw: Any?) -> [CLLocationCoordinate2D] {
    (raw as? [[Double]] ?? []).compactMap {
      $0.count >= 2 ? CLLocationCoordinate2D(latitude: $0[0], longitude: $0[1]) : nil
    }
  }
}

/// Parsed result of a "startRecording" / "stopRecording" call to Flutter.
/// Missing, malformed, or failed replies are always treated as errors.
enum CarRecordingReply: Equatable {
  case ok(code: String)
  case error(code: String, message: String)

  static func parse(_ raw: Any?) -> CarRecordingReply {
    if let err = raw as? FlutterError {
      let msg = err.message?.trimmingCharacters(in: .whitespacesAndNewlines)
      return .error(
        code: err.code,
        message: (msg?.isEmpty == false) ? msg! : "Could not update tracking on your iPhone.")
    }
    if let obj = raw as? NSObject, let notImpl = FlutterMethodNotImplemented as? NSObject,
      obj === notImpl
    {
      return .error(
        code: "not_implemented",
        message: "Tracking is not available. Open Atlix on your iPhone.")
    }
    guard let dict = raw as? [String: Any], let ok = dict["ok"] as? Bool else {
      return .error(
        code: "no_reply",
        message: "No response from Atlix on your iPhone. Open the app and try again.")
    }
    let code = dict["code"] as? String ?? (ok ? "ok" : "error")
    if ok {
      return .ok(code: code)
    }
    let msg = (dict["message"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines)
    return .error(
      code: code,
      message: (msg?.isEmpty == false) ? msg! : "Could not update tracking on your iPhone.")
  }
}

/// The phone's in-app waypoint directions ("phoneDirections" message).
struct CarPhoneDirections {
  let active: Bool
  let id: String
  let name: String
  let coordinate: CLLocationCoordinate2D
  let mode: String

  static let inactive = CarPhoneDirections(
    active: false, id: "", name: "", coordinate: CLLocationCoordinate2D(), mode: "driving")

  init(active: Bool, id: String, name: String, coordinate: CLLocationCoordinate2D, mode: String) {
    self.active = active
    self.id = id
    self.name = name
    self.coordinate = coordinate
    self.mode = mode
  }

  init?(json: [String: Any]) {
    guard (json["active"] as? Bool) == true else {
      self = .inactive
      return
    }
    guard let lat = json["lat"] as? Double, let lon = json["lon"] as? Double else { return nil }
    active = true
    id = json["id"] as? String ?? "phone"
    name = json["name"] as? String ?? "Waypoint"
    coordinate = CLLocationCoordinate2D(latitude: lat, longitude: lon)
    mode = json["mode"] as? String ?? "driving"
  }
}

/// Bridge between the Flutter app and the CarPlay scene. Flutter pushes the
/// snapshot over the "dev.markcwatson.atlix/car" MethodChannel; it is also
/// saved to Application Support so CarPlay can start with the phone UI
/// closed (then hike buttons are disabled and routes come from the cache).
final class CarBridge {
  static let shared = CarBridge()
  static let channelName = "dev.markcwatson.atlix/car"

  private(set) var snapshot = CarSnapshot()
  private var channel: FlutterMethodChannel?
  /// Callback gets the snapshot and whether pins/routes changed (false for
  /// recording-only updates, so the map isn't redrawn every few seconds).
  private var observers: [UUID: (CarSnapshot, Bool) -> Void] = [:]
  private var routeSeq = 0
  /// Reason from the latest straight-line answer, for the target it was for.
  private(set) var straightLineStatus: (targetId: String, reason: String)?
  /// Latest phone directions. Kept in memory only, so a relaunched app
  /// never revives an old trip.
  private(set) var phoneDirections = CarPhoneDirections.inactive
  private var phoneDirectionsObservers: [UUID: (CarPhoneDirections) -> Void] = [:]

  /// Mapbox public token from the build (Info.plist MBXAccessToken, set from
  /// MAPBOX_PUBLIC_TOKEN in .env by the "Car Info.plist" build phase). Never
  /// stored with the snapshot.
  static var mapboxToken: String {
    (Bundle.main.object(forInfoDictionaryKey: "MBXAccessToken") as? String) ?? ""
  }

  /// True while the Flutter engine is attached (phone app process running).
  var engineAttached: Bool { channel != nil }

  private init() {
    if let json = Self.readJSON("snapshot.json") { snapshot = CarSnapshot(json: json) }
  }

  func attach(messenger: FlutterBinaryMessenger) {
    let ch = FlutterMethodChannel(name: Self.channelName, binaryMessenger: messenger)
    ch.setMethodCallHandler { [weak self] call, result in
      guard let self else { return result(nil) }
      switch call.method {
      case "snapshot":
        if let s = call.arguments as? String, let data = s.data(using: .utf8),
          let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any]
        {
          Self.writeData(data, "snapshot.json")
          DispatchQueue.main.async { self.update(CarSnapshot(json: json), staticChanged: true) }
        }
        result(true)
      case "recording":
        if let s = call.arguments as? String, let data = s.data(using: .utf8),
          let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any]
        {
          DispatchQueue.main.async {
            var snap = self.snapshot
            snap.applyRecording(json)
            self.update(snap, staticChanged: false)
          }
        }
        result(true)
      case "phoneDirections":
        if let s = call.arguments as? String, let data = s.data(using: .utf8),
          let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
          let pd = CarPhoneDirections(json: json)
        {
          DispatchQueue.main.async {
            self.phoneDirections = pd
            self.phoneDirectionsObservers.values.forEach { $0(pd) }
          }
        }
        result(true)
      default:
        result(FlutterMethodNotImplemented)
      }
    }
    channel = ch
  }

  private func update(_ s: CarSnapshot, staticChanged: Bool) {
    snapshot = s
    observers.values.forEach { $0(s, staticChanged) }
  }

  @discardableResult
  func observe(_ cb: @escaping (CarSnapshot, Bool) -> Void) -> UUID {
    let id = UUID()
    observers[id] = cb
    return id
  }

  func removeObserver(_ id: UUID) { observers.removeValue(forKey: id) }

  func requestSnapshot() { channel?.invokeMethod("requestSnapshot", arguments: nil) }

  /// Asks Flutter to resend the phone's directions (CarPlay just connected).
  func requestPhoneDirections() {
    channel?.invokeMethod("requestPhoneDirections", arguments: nil)
  }

  /// Tells Flutter the driver ended navigation on CarPlay, so the phone's
  /// in-app directions end too.
  func notifyNavigationEnded() {
    channel?.invokeMethod("carNavigationEnded", arguments: nil)
  }

  @discardableResult
  func observePhoneDirections(_ cb: @escaping (CarPhoneDirections) -> Void) -> UUID {
    let id = UUID()
    phoneDirectionsObservers[id] = cb
    return id
  }

  func removePhoneDirectionsObserver(_ id: UUID) {
    phoneDirectionsObservers.removeValue(forKey: id)
  }

  /// Starts / stops GPS tracking through the Flutter HikeTrackCubit.
  /// Completion always receives an explicit CarRecordingReply; missing or
  /// failed replies are reported as errors.
  func setRecording(_ on: Bool, completion: @escaping (CarRecordingReply) -> Void) {
    guard let channel else {
      return completion(
        .error(
          code: "detached",
          message: "Open Atlix on your iPhone to start or stop tracking."))
    }
    channel.invokeMethod(on ? "startRecording" : "stopRecording", arguments: nil) { r in
      let reply = CarRecordingReply.parse(r)
      DispatchQueue.main.async { completion(reply) }
    }
  }

  /// Fetches a driving route via Flutter (Mapbox Directions). Completion
  /// gets the route and whether it is fresh (false = cached copy for the
  /// same target, used when offline, detached, failed or timed out after
  /// 20 s). Only the latest request completes; older replies are dropped.
  func requestRoute(
    targetId: String, from: CLLocationCoordinate2D, to: CLLocationCoordinate2D,
    completion: @escaping (CarRouteData?, Bool) -> Void
  ) {
    routeSeq += 1
    let seq = routeSeq
    var done = false
    let finish: (CarRouteData?, Bool) -> Void = { [weak self] r, fresh in
      guard let self, !done, seq == self.routeSeq else { return }
      done = true
      completion(r, fresh)
    }
    let cached: () -> CarRouteData? = {
      guard let j = Self.readJSON("route.json"), let r = CarRouteData(json: j),
        r.targetId == targetId
      else { return nil }
      if let lat = j["targetLat"] as? Double, let lon = j["targetLon"] as? Double {
        let saved = CLLocationCoordinate2D(latitude: lat, longitude: lon)
        return CarGeo.distance(saved, to) <= 10 ? r : nil
      }
      // Older caches don't record the destination. Truck and camp share one
      // id, so reuse such a route only if its geometry still fits the target.
      if targetId == "__camp__" {
        return abs(CarGeo.distance(r.end, to) - r.offRoadMeters) <= 10 ? r : nil
      }
      return r
    }
    guard let channel else { return finish(cached(), false) }
    let args: [String: Any] = [
      "targetId": targetId, "fromLat": from.latitude, "fromLon": from.longitude,
      "toLat": to.latitude, "toLon": to.longitude,
    ]
    DispatchQueue.main.asyncAfter(deadline: .now() + 20) { finish(cached(), false) }
    channel.invokeMethod("requestRoute", arguments: args) { r in
      var route: CarRouteData?
      var routeData: Data?
      var straightReason: String?
      if let s = r as? String, let data = s.data(using: .utf8),
        let j = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
        let parsed = CarRouteData(json: j)
      {
        if let why = parsed.straightLineReason {
          straightReason = why
        } else {
          routeData = data
          route = parsed
        }
      }
      DispatchQueue.main.async {
        // A reply for a replaced or cancelled request must not change the
        // current trip's status or its offline cache.
        guard let self, !done, seq == self.routeSeq else { return }
        if let route, let routeData {
          Self.writeData(routeData, "route.json")
          self.straightLineStatus = nil
          finish(route, true)
        } else {
          self.straightLineStatus = straightReason.map { (targetId: targetId, reason: $0) }
          finish(cached(), false)
        }
      }
    }
  }

  /// Drops any pending route reply (navigation ended).
  func cancelRouteRequests() {
    routeSeq += 1
    channel?.invokeMethod("cancelRoute", arguments: nil)
  }

  // MARK: storage

  private static var dir: URL? {
    guard
      let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)
        .first
    else { return nil }
    var d = base.appendingPathComponent("car", isDirectory: true)
    try? FileManager.default.createDirectory(at: d, withIntermediateDirectories: true)
    // Cache only (snapshot + last route): keep it out of iCloud/device backups.
    var values = URLResourceValues()
    values.isExcludedFromBackup = true
    try? d.setResourceValues(values)
    return d
  }

  private static func writeData(_ data: Data, _ name: String) {
    guard let url = dir?.appendingPathComponent(name) else { return }
    try? data.write(to: url, options: .atomic)
  }

  private static func readJSON(_ name: String) -> [String: Any]? {
    guard let url = dir?.appendingPathComponent(name), let data = try? Data(contentsOf: url)
    else { return nil }
    return try? JSONSerialization.jsonObject(with: data) as? [String: Any]
  }
}

/// Geo helpers shared with the Dart side's car_directions.dart.
enum CarGeo {
  static func distance(_ a: CLLocationCoordinate2D, _ b: CLLocationCoordinate2D) -> Double {
    CLLocation(latitude: a.latitude, longitude: a.longitude)
      .distance(from: CLLocation(latitude: b.latitude, longitude: b.longitude))
  }

  static func bearing(_ a: CLLocationCoordinate2D, _ b: CLLocationCoordinate2D) -> Double {
    let la1 = a.latitude * .pi / 180, la2 = b.latitude * .pi / 180
    let dl = (b.longitude - a.longitude) * .pi / 180
    let y = sin(dl) * cos(la2)
    let x = cos(la1) * sin(la2) - sin(la1) * cos(la2) * cos(dl)
    return (atan2(y, x) * 180 / .pi + 360).truncatingRemainder(dividingBy: 360)
  }

  static func compass(_ b: Double) -> String {
    let pts = ["N", "NNE", "NE", "ENE", "E", "ESE", "SE", "SSE", "S", "SSW", "SW", "WSW", "W", "WNW", "NW", "NNW"]
    return pts[Int((b.truncatingRemainder(dividingBy: 360) / 22.5).rounded()) % 16]
  }

  static func distanceToLine(_ p: CLLocationCoordinate2D, _ line: [CLLocationCoordinate2D]) -> Double {
    guard line.count > 1 else { return line.first.map { distance(p, $0) } ?? .infinity }
    let r = 6_371_000.0, k = cos(p.latitude * .pi / 180)
    func xy(_ c: CLLocationCoordinate2D) -> (Double, Double) {
      ((c.longitude - p.longitude) * .pi / 180 * r * k, (c.latitude - p.latitude) * .pi / 180 * r)
    }
    var best = Double.infinity
    for i in 0..<(line.count - 1) {
      let (ax, ay) = xy(line[i]), (bx, by) = xy(line[i + 1])
      let dx = bx - ax, dy = by - ay, len2 = dx * dx + dy * dy
      let t = len2 == 0 ? 0 : max(0, min(1, -(ax * dx + ay * dy) / len2))
      let px = ax + t * dx, py = ay + t * dy
      best = min(best, (px * px + py * py).squareRoot())
    }
    return best
  }

  /// Where a position falls relative to a route polyline.
  struct RouteProjection {
    var distance: Double
    var segmentIndex: Int
    var along: Double
    var segmentBearing: Double
  }

  /// Same rules as projectOnPolyline() in lib/services/car/car_directions.dart.
  static func project(_ p: CLLocationCoordinate2D, _ line: [CLLocationCoordinate2D]) -> RouteProjection {
    guard line.count > 1 else {
      return RouteProjection(distance: line.first.map { distance(p, $0) } ?? .infinity, segmentIndex: 0, along: 0, segmentBearing: 0)
    }
    let r = 6_371_000.0, k = cos(p.latitude * .pi / 180)
    func xy(_ c: CLLocationCoordinate2D) -> (Double, Double) {
      ((c.longitude - p.longitude) * .pi / 180 * r * k, (c.latitude - p.latitude) * .pi / 180 * r)
    }
    let n = line.count - 1
    var dist = [Double](repeating: 0, count: n)
    var tOn = [Double](repeating: 0, count: n)
    var lens = [Double](repeating: 0, count: n)
    for i in 0..<n {
      let (ax, ay) = xy(line[i]), (bx, by) = xy(line[i + 1])
      let dx = bx - ax, dy = by - ay
      let len2 = dx * dx + dy * dy
      lens[i] = len2.squareRoot()
      let t = len2 == 0 ? 0 : max(0, min(1, -(ax * dx + ay * dy) / len2))
      tOn[i] = t
      dist[i] = hypot(ax + t * dx, ay + t * dy)
    }
    var best = 0
    for i in 1..<n where dist[i] < dist[best] - 0.5 { best = i }
    while best < n - 1, tOn[best] >= 0.999, tOn[best + 1] > 0.001, dist[best + 1] <= dist[best] + 0.5 {
      best += 1
    }
    var along = 0.0
    for i in 0..<best { along += lens[i] }
    along += lens[best] * tOn[best]
    return RouteProjection(
      distance: dist[best], segmentIndex: best, along: along,
      segmentBearing: bearing(line[best], line[best + 1]))
  }

  static func polylineLength(_ line: [CLLocationCoordinate2D]) -> Double {
    guard line.count > 1 else { return 0 }
    return (0..<(line.count - 1)).reduce(0) { $0 + distance(line[$1], line[$1 + 1]) }
  }

  static func bearingDifference(_ a: Double, _ b: Double) -> Double {
    let d = ((a - b).truncatingRemainder(dividingBy: 360) + 360).truncatingRemainder(dividingBy: 360)
    return d > 180 ? 360 - d : d
  }

  static func format(_ meters: Double, metric: Bool) -> String {
    if metric {
      return meters >= 1000 ? String(format: "%.1f km", meters / 1000) : "\(Int(meters.rounded())) m"
    }
    let mi = meters / 1609.344
    return mi >= 0.2 ? String(format: "%.1f mi", mi) : "\(Int((meters * 3.28084).rounded())) ft"
  }
}

/// Route line trimming and guidance camera placement shared by the CarPlay
/// map (mirrored by CarGuidanceView in the Android Auto code).
enum CarGuidanceView {
  /// The part of the route still ahead of the vehicle: starts at the point on
  /// the route nearest to [here] and runs to the end of the route, so the
  /// line already driven disappears. When the vehicle is farther than
  /// [maxDistance] from the route (off route, before a reroute), the whole
  /// route is returned so the driver can see where to rejoin it.
  static func remainingRoute(
    from here: CLLocationCoordinate2D, line: [CLLocationCoordinate2D], maxDistance: Double = 60
  ) -> [CLLocationCoordinate2D] {
    guard line.count > 1 else { return line }
    let proj = CarGeo.project(here, line)
    guard proj.distance <= maxDistance else { return line }
    let i = min(max(proj.segmentIndex, 0), line.count - 2)
    let a = line[i], b = line[i + 1]
    // Fraction along this segment, in the same planar approximation project() uses.
    let r = 6_371_000.0, k = cos(here.latitude * .pi / 180)
    func xy(_ c: CLLocationCoordinate2D) -> (Double, Double) {
      ((c.longitude - here.longitude) * .pi / 180 * r * k, (c.latitude - here.latitude) * .pi / 180 * r)
    }
    let (ax, ay) = xy(a), (bx, by) = xy(b)
    let dx = bx - ax, dy = by - ay, len2 = dx * dx + dy * dy
    let t = len2 == 0 ? 0 : max(0, min(1, -(ax * dx + ay * dy) / len2))
    let snapped = CLLocationCoordinate2D(
      latitude: a.latitude + (b.latitude - a.latitude) * t,
      longitude: a.longitude + (b.longitude - a.longitude) * t)
    var out: [CLLocationCoordinate2D] = [snapped]
    out.append(contentsOf: line[(i + 1)...])
    // Drop a duplicate when the vehicle is right on the next vertex.
    while out.count >= 2, CarGeo.distance(out[0], out[1]) < 0.3 { out.removeFirst() }
    return out.count >= 2 ? out : []
  }

  /// Camera padding, in points.
  struct Padding: Equatable {
    var top: Double = 0
    var left: Double = 0
    var bottom: Double = 0
    var right: Double = 0
    static let zero = Padding()
  }

  /// Where the vehicle is placed vertically in the open area: a bit below
  /// the middle, so more of the road ahead is visible.
  static let verticalFraction = 0.60
  /// When the safe area doesn't reveal the maneuver card, assume the card
  /// covers this share of the width on the leading side.
  static let fallbackCardFraction = 0.50

  /// Padding that puts the followed vehicle halfway between the trailing
  /// edge of the directions card and the trailing edge of the screen, and
  /// slightly below the vertical middle of the open area.
  ///
  /// [safe*] are the map's safe area insets, which CarPlay shrinks to the
  /// area the guidance panel leaves visible. If neither side inset is large
  /// enough to be the card, the card is estimated on the leading side.
  static func guidancePadding(
    width: Double, height: Double,
    safeTop: Double, safeLeft: Double, safeBottom: Double, safeRight: Double,
    rtl: Bool = false
  ) -> Padding {
    guard width > 1, height > 1 else { return .zero }
    var openLeft = max(0, min(safeLeft, width))
    var openRight = width - max(0, min(safeRight, width))
    let cardInset = width * 0.15
    if safeLeft < cardInset, safeRight < cardInset {
      let card = width * fallbackCardFraction
      if rtl { openRight = min(openRight, width - card) } else { openLeft = max(openLeft, card) }
    }
    if openRight - openLeft < width * 0.2 {
      openLeft = 0
      openRight = width
    }
    let desiredX = (openLeft + openRight) / 2
    let openTop = max(0, min(safeTop, height))
    let openBottom = height - max(0, min(safeBottom, height))
    let desiredY =
      openBottom > openTop
      ? openTop + (openBottom - openTop) * verticalFraction : height * verticalFraction
    var p = Padding()
    let dx = 2 * desiredX - width
    if dx >= 0 { p.left = dx } else { p.right = -dx }
    let dy = 2 * desiredY - height
    if dy >= 0 { p.top = dy } else { p.bottom = -dy }
    p.left = min(p.left, width * 0.9)
    p.right = min(p.right, width * 0.9)
    p.top = min(p.top, height * 0.9)
    p.bottom = min(p.bottom, height * 0.9)
    return p
  }

  /// Screen point where the camera centre (the vehicle, while following) is
  /// drawn for [p]. Inverse of the padding above; used by tests.
  static func cameraPoint(width: Double, height: Double, padding p: Padding) -> (x: Double, y: Double) {
    ((width + p.left - p.right) / 2, (height + p.top - p.bottom) / 2)
  }

  /// Shorter alternatives for a maneuver instruction, longest first. CarPlay
  /// and Android Auto pick the variant that fits, so a narrow card can show
  /// "Turn left" instead of "Turn left onto Lucasville Road.".
  static func instructionVariants(_ text: String) -> [String] {
    var out = [text]
    let lower = text.lowercased()
    for sep in [" onto ", " toward ", " towards "] {
      if let r = lower.range(of: sep) {
        let head = String(text[..<r.lowerBound]).trimmingCharacters(in: .whitespaces)
        if head.count >= 4, !out.contains(head) { out.append(head) }
        break
      }
    }
    return out
  }
}
