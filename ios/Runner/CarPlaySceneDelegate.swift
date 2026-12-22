import CarPlay
import MapboxMaps
import UIKit

/// CarPlay scene (navigation app). Only shows up in CarPlay when the app is
/// signed with com.apple.developer.carplay-maps; see
/// docs/carplay-android-auto.md for the feature switch.
final class CarPlaySceneDelegate: UIResponder, CPTemplateApplicationSceneDelegate {
  private var controller: CarPlayController?

  func templateApplicationScene(
    _ templateApplicationScene: CPTemplateApplicationScene,
    didConnect interfaceController: CPInterfaceController, to window: CPWindow
  ) {
    controller = CarPlayController(interfaceController: interfaceController, window: window)
  }

  func templateApplicationScene(
    _ templateApplicationScene: CPTemplateApplicationScene,
    didDisconnect interfaceController: CPInterfaceController, from window: CPWindow
  ) {
    controller?.tearDown()
    controller = nil
  }
}

/// Map view controller drawn on the car display.
final class CarMapViewController: UIViewController {
  var mapView: MapView?
  var cancelables = Set<AnyCancelable>()
  /// Called when the safe area changes (CarPlay panels can change it).
  var onSafeAreaChange: (() -> Void)?
  /// Screen point of the camera centre when a drag gesture began.
  private var dragAnchor: CGPoint?

  override func viewSafeAreaInsetsDidChange() {
    super.viewSafeAreaInsetsDidChange()
    onSafeAreaChange?()
  }

  func dragBegan() {
    guard let mv = mapView else { return }
    mv.viewport.idle()
    dragAnchor = CGPoint(x: mv.bounds.midX, y: mv.bounds.midY)
  }

  /// Moves the map with the finger: [translation] is the total drag since
  /// the gesture began.
  func dragChanged(translation: CGPoint) {
    guard let mv = mapView else { return }
    if dragAnchor == nil { dragBegan() }
    guard let a = dragAnchor else { return }
    let c = CGPoint(x: a.x - translation.x, y: a.y - translation.y)
    mv.mapboxMap.setCamera(to: CameraOptions(center: mv.mapboxMap.coordinate(for: c)))
  }

  func dragEnded() {
    dragAnchor = nil
  }

  func setUp(token: String) {
    if !token.isEmpty { MapboxOptions.accessToken = token }
    let mv = MapView(
      frame: view.bounds,
      mapInitOptions: MapInitOptions(
        cameraOptions: CameraOptions(zoom: 14), styleURI: .satelliteStreets))
    mv.autoresizingMask = [.flexibleWidth, .flexibleHeight]
    mv.ornaments.options.scaleBar.visibility = .hidden
    mv.ornaments.options.compass.visibility = .hidden
    mv.location.options.puckType = .puck2D(.makeDefault(showBearing: true))
    mv.location.options.puckBearing = .course
    mv.location.options.puckBearingEnabled = true
    view.addSubview(mv)
    mapView = mv
    follow()
  }

  func follow() {
    guard let mv = mapView else { return }
    mv.viewport.transition(
      to: mv.viewport.makeFollowPuckViewportState(
        options: FollowPuckViewportStateOptions(zoom: 15, bearing: .course, pitch: 0)))
  }

  /// Frames the map so the vehicle and [target] are both visible: zooms out
  /// for a far waypoint, in for a close one. [insets] keep both points clear
  /// of the CarPlay bars and the trip preview card.
  func frame(vehicle: CLLocationCoordinate2D?, target: CLLocationCoordinate2D, insets: UIEdgeInsets) {
    guard let mv = mapView else { return }
    mv.viewport.idle()
    guard let vehicle else {
      mv.camera.ease(to: CameraOptions(center: target, padding: insets, zoom: 14), duration: 0.4)
      return
    }
    let fitted =
      (try? mv.mapboxMap.camera(
        for: [vehicle, target],
        camera: CameraOptions(padding: insets, bearing: 0, pitch: 0),
        coordinatesPadding: nil, maxZoom: 16, offset: nil)) ?? CameraOptions(center: target, zoom: 13)
    mv.camera.ease(to: fitted, duration: 0.5)
  }

  func zoom(by delta: Double) {
    guard let mv = mapView else { return }
    mv.camera.ease(
      to: CameraOptions(zoom: mv.mapboxMap.cameraState.zoom + delta), duration: 0.3)
  }

  func pan(dx: CGFloat, dy: CGFloat) {
    guard let mv = mapView else { return }
    mv.viewport.idle()
    let c = CGPoint(x: mv.bounds.midX + dx, y: mv.bounds.midY + dy)
    mv.camera.ease(to: CameraOptions(center: mv.mapboxMap.coordinate(for: c)), duration: 0.3)
  }
}

final class CarPlayController: NSObject, CPMapTemplateDelegate {
  private let ic: CPInterfaceController
  private let window: CPWindow
  private let mapVC = CarMapViewController()
  private let mapTemplate = CPMapTemplate()
  private var observerId: UUID?
  private var pins: PointAnnotationManager?
  private var previewPins: PointAnnotationManager?
  private var routeLines: PolylineAnnotationManager?
  private var guideLine: PolylineAnnotationManager?
  private var lastLocation: CLLocationCoordinate2D?
  private var course: Double = 0

  // Guidance
  private var target: CarTarget?
  private var trip: CPTrip?
  private var session: CPNavigationSession?
  private var route: CarRouteData?
  /// The route came from Directions this trip (not the offline cache).
  private var routeFresh = false
  private var stepIndex = 0
  /// Past the end of the road: straight-line guidance for the final leg.
  /// Only set when the route's end is reached, never because a fetch failed.
  private var pastRoadEnd = false
  private var routeInFlight = false
  /// Earliest time for the next Directions request, and the backoff
  /// (15 s, 30 s, 60 s ... 5 min) after failures or repeated off-route.
  private var nextRouteAttempt = Date.distantPast
  private var routeBackoff: TimeInterval = 15
  private var lastManeuverKey = ""

  // Waypoint preview (selected in the list, before Go)
  private var previewTarget: CarTarget?
  /// The preview trip on screen, kept so "Overview" can re-frame the map.
  /// Preview was framed before the first GPS fix; re-frame once it arrives.
  private var previewNeedsVehicle = false
  /// The driver moved the map (pan, drag or zoom) during the preview: don't
  /// re-frame it automatically until they ask with the overview button.
  private var previewUserMovedMap = false
  /// CarPlay panning mode is showing (map buttons are hidden then).
  private var panningInterfaceVisible = false
  private var previewObserverId: UUID?
  /// Last phone directions applied, so recording/snapshot churn or a
  /// repeated message doesn't restart a trip.
  private var phoneDirectionsActive = false
  private var phoneTargetId: String?
  /// True while the running session is the phone's directions.
  private var sessionFromPhone = false
  /// The driver cancelled (or ended) the phone's trip on CarPlay: don't
  /// restart it from the stored phone state until the phone's directions
  /// change or end.
  private var phoneTripDismissedId: String?
  /// Set while ending because the phone ended, so CarPlay doesn't echo
  /// "ended" back to the phone.
  private var endingFromPhone = false

  private var snap: CarSnapshot { CarBridge.shared.snapshot }

  init(interfaceController: CPInterfaceController, window: CPWindow) {
    ic = interfaceController
    self.window = window
    super.init()
    window.rootViewController = mapVC
    mapVC.setUp(token: CarBridge.mapboxToken)
    mapVC.onSafeAreaChange = { [weak self] in
      guard let self, self.previewTarget != nil, self.session == nil,
        !self.previewUserMovedMap
      else { return }
      self.framePreview()
    }
    mapTemplate.mapDelegate = self
    mapTemplate.automaticallyHidesNavigationBar = false
    configureButtons()
    ic.setRootTemplate(mapTemplate, animated: false, completion: nil)
    if let mv = mapVC.mapView {
      pins = mv.annotations.makePointAnnotationManager(id: "car-pins")
      previewPins = mv.annotations.makePointAnnotationManager(id: "car-preview")
      routeLines = mv.annotations.makePolylineAnnotationManager(id: "car-routes")
      guideLine = mv.annotations.makePolylineAnnotationManager(id: "car-guide")
      mv.location.onLocationChange.observe { [weak self] locs in
        guard let self, let l = locs.last else { return }
        if let prev = self.lastLocation, CarGeo.distance(prev, l.coordinate) > 3 {
          self.course = CarGeo.bearing(prev, l.coordinate)
        }
        self.lastLocation = l.coordinate
        if self.previewNeedsVehicle, self.previewTarget != nil, self.session == nil,
          !self.previewUserMovedMap
        {
          self.framePreview()
        }
        self.onLocation(l.coordinate)
      }.store(in: &mapVC.cancelables)
    }
    observerId = CarBridge.shared.observe { [weak self] _, staticChanged in
      if staticChanged { self?.refresh() } else { self?.updateBarButtons() }
    }
    CarBridge.shared.requestSnapshot()
    previewObserverId = CarBridge.shared.observePhoneDirections { [weak self] pd in
      self?.applyPhoneDirections(pd)
    }
    CarBridge.shared.requestPhoneDirections()
    refresh()
    applyPhoneDirections(CarBridge.shared.phoneDirections)
    if CarBridge.mapboxToken.isEmpty {
      alert("Map unavailable: this build has no Mapbox token.")
    }
  }

  func tearDown() {
    if let id = observerId { CarBridge.shared.removeObserver(id) }
    if let id = previewObserverId { CarBridge.shared.removePhoneDirectionsObserver(id) }
    session?.cancelTrip()
    mapVC.cancelables.removeAll()
  }

  // MARK: templates

  private func sf(_ name: String) -> UIImage {
    UIImage(systemName: name) ?? UIImage()
  }

  private func configureButtons() {
    let zoomIn = CPMapButton { [weak self] _ in self?.mapVC.zoom(by: 1) }
    zoomIn.image = sf("plus.magnifyingglass")
    let zoomOut = CPMapButton { [weak self] _ in self?.mapVC.zoom(by: -1) }
    zoomOut.image = sf("minus.magnifyingglass")
    let recenter = CPMapButton { [weak self] _ in self?.mapVC.follow() }
    recenter.image = sf("location.fill")
    let pan = CPMapButton { [weak self] _ in
      self?.mapTemplate.showPanningInterface(animated: true)
    }
    pan.image = sf("arrow.up.and.down.and.arrow.left.and.right")
    mapTemplate.mapButtons = [recenter, zoomIn, zoomOut, pan]
    updateBarButtons()
  }

  private func updateBarButtons() {
    if previewTarget != nil, session == nil {
      // Waypoint preview: a clear way out before committing with Go.
      mapTemplate.leadingNavigationBarButtons = [
        CPBarButton(title: "Cancel") { [weak self] _ in self?.cancelPreview() }
      ]
      if panningInterfaceVisible {
        // CarPlay hides the map buttons in panning mode and offers no way
        // out, so the bar needs a Done button. Cancel stays.
        mapTemplate.trailingNavigationBarButtons = [
          CPBarButton(title: "Done") { [weak self] _ in
            self?.mapTemplate.dismissPanningInterface(animated: true)
          }
        ]
        return
      }
      mapTemplate.trailingNavigationBarButtons = []
      // Keep pan and zoom so the driver can move the map to see the
      // waypoint (drag isn't available in every vehicle). Overview
      // re-frames the vehicle and the waypoint.
      let overview = CPMapButton { [weak self] _ in
        self?.previewUserMovedMap = false
        self?.framePreview()
      }
      overview.image = sf("arrow.down.left.and.arrow.up.right")
      let zoomIn = CPMapButton { [weak self] _ in
        self?.previewUserMovedMap = true
        self?.mapVC.zoom(by: 1)
      }
      zoomIn.image = sf("plus.magnifyingglass")
      let zoomOut = CPMapButton { [weak self] _ in
        self?.previewUserMovedMap = true
        self?.mapVC.zoom(by: -1)
      }
      zoomOut.image = sf("minus.magnifyingglass")
      let pan = CPMapButton { [weak self] _ in
        self?.mapTemplate.showPanningInterface(animated: true)
      }
      pan.image = sf("arrow.up.and.down.and.arrow.left.and.right")
      mapTemplate.mapButtons = [overview, zoomIn, zoomOut, pan]
      return
    }
    let zoomIn = CPMapButton { [weak self] _ in self?.mapVC.zoom(by: 1) }
    zoomIn.image = sf("plus.magnifyingglass")
    let zoomOut = CPMapButton { [weak self] _ in self?.mapVC.zoom(by: -1) }
    zoomOut.image = sf("minus.magnifyingglass")
    let recenter = CPMapButton { [weak self] _ in self?.mapVC.follow() }
    recenter.image = sf("location.fill")
    let pan = CPMapButton { [weak self] _ in
      self?.mapTemplate.showPanningInterface(animated: true)
    }
    pan.image = sf("arrow.up.and.down.and.arrow.left.and.right")
    mapTemplate.mapButtons = [recenter, zoomIn, zoomOut, pan]
    let wp = CPBarButton(title: "Waypoints") { [weak self] _ in self?.showWaypointList() }
    mapTemplate.leadingNavigationBarButtons = [wp]
    if session != nil {
      mapTemplate.trailingNavigationBarButtons = [
        CPBarButton(title: "End") { [weak self] _ in self?.endNavigation() }
      ]
      return
    }
    let recording = snap.recordingStatus == "recording" || snap.recordingStatus == "paused"
    let hike = CPBarButton(title: recording ? "Stop Hike" : "Start Hike") { [weak self] _ in
      self?.toggleRecording(stop: recording)
    }
    hike.isEnabled = CarBridge.shared.engineAttached && (recording || snap.canStart)
    mapTemplate.trailingNavigationBarButtons = [hike]
  }

  private func toggleRecording(stop: Bool) {
    CarBridge.shared.setRecording(!stop) { [weak self] err in
      if let err { self?.alert(err) } else if stop {
        self?.alert("Hike stopped. Save it on your phone when you're parked.")
      }
    }
  }

  private func alert(_ text: String) {
    let a = CPAlertTemplate(
      titleVariants: [text],
      actions: [
        CPAlertAction(title: "OK", style: .cancel) { [weak self] _ in
          self?.ic.dismissTemplate(animated: true, completion: nil)
        }
      ])
    ic.presentTemplate(a, animated: true, completion: nil)
  }

  private func showWaypointList() {
    let here = lastLocation
    var items: [CPListItem] = []
    if let camp = snap.camp {
      let detail = here.map { CarGeo.format(CarGeo.distance($0, camp.coordinate), metric: snap.metric) }
      let item = CPListItem(text: camp.name, detailText: detail, image: sf("car.fill"))
      item.handler = { [weak self] _, done in
        self?.preview(camp)
        done()
      }
      items.append(item)
    }
    let sorted = snap.waypoints.map { w -> (CarWaypoint, Double) in
      (w, here.map { CarGeo.distance($0, w.coordinate) } ?? 0)
    }.sorted { $0.1 < $1.1 }
    for (w, dist) in sorted.prefix(CPListTemplate.maximumItemCount - items.count) {
      let detail = here == nil ? w.type : "\(CarGeo.format(dist, metric: snap.metric)) · \(w.type)"
      let item = CPListItem(text: w.name, detailText: detail, image: pinImage(w.colorHex))
      item.handler = { [weak self] _, done in
        self?.preview(CarTarget(id: w.id, name: w.name, coordinate: w.coordinate, isCamp: false))
        done()
      }
      items.append(item)
    }
    let list = CPListTemplate(
      title: "Waypoints", sections: [CPListSection(items: items)])
    if items.isEmpty {
      list.emptyViewTitleVariants = ["No waypoints yet"]
      list.emptyViewSubtitleVariants = ["Save pins on your phone to see them here."]
    }
    ic.pushTemplate(list, animated: true, completion: nil)
  }

  // MARK: annotations

  private func color(_ hex: String) -> UIColor {
    var v: UInt64 = 0
    Scanner(string: hex.replacingOccurrences(of: "#", with: "")).scanHexInt64(&v)
    return UIColor(
      red: CGFloat((v >> 16) & 0xFF) / 255, green: CGFloat((v >> 8) & 0xFF) / 255,
      blue: CGFloat(v & 0xFF) / 255, alpha: 1)
  }

  private func pinImage(_ hex: String) -> UIImage {
    let cfg = UIImage.SymbolConfiguration(pointSize: 28, weight: .bold)
    return (UIImage(systemName: "mappin.circle.fill", withConfiguration: cfg) ?? UIImage())
      .withTintColor(color(hex), renderingMode: .alwaysOriginal)
  }

  private func refresh() {
    updateBarButtons()
    var anns: [PointAnnotation] = []
    for w in snap.waypoints {
      var a = PointAnnotation(coordinate: w.coordinate)
      a.image = .init(image: pinImage(w.colorHex), name: "pin-\(w.colorHex)")
      a.textField = w.name
      a.textSize = 12
      a.textOffset = [0, 1.6]
      a.textColor = StyleColor(.white)
      a.textHaloColor = StyleColor(.black)
      a.textHaloWidth = 1
      anns.append(a)
    }
    if let camp = snap.camp {
      var a = PointAnnotation(coordinate: camp.coordinate)
      let img = (UIImage(systemName: "car.circle.fill", withConfiguration: UIImage.SymbolConfiguration(pointSize: 32)) ?? UIImage())
        .withTintColor(.systemGreen, renderingMode: .alwaysOriginal)
      a.image = .init(image: img, name: "camp")
      a.textField = camp.name
      a.textSize = 12
      a.textOffset = [0, 1.8]
      a.textColor = StyleColor(.white)
      a.textHaloColor = StyleColor(.black)
      a.textHaloWidth = 1
      anns.append(a)
    }
    pins?.annotations = anns
    drawPreviewHighlight()
    routeLines?.annotations = snap.routes.filter { $0.count > 1 }.map {
      var l = PolylineAnnotation(lineCoordinates: $0)
      l.lineColor = StyleColor(.systemOrange)
      l.lineWidth = 4
      return l
    }
  }

  private func drawGuide() {
    guard let here = lastLocation, let target else {
      guideLine?.annotations = []
      return
    }
    var lines: [PolylineAnnotation] = []
    if let route, !pastRoadEnd {
      var l = PolylineAnnotation(lineCoordinates: route.geometry)
      l.lineColor = StyleColor(.systemBlue)
      l.lineWidth = 7
      lines.append(l)
      if route.offRoadMeters > 50 {
        var o = PolylineAnnotation(lineCoordinates: [route.end, target.coordinate])
        o.lineColor = StyleColor(.systemYellow)
        o.lineWidth = 3
        lines.append(o)
      }
    } else {
      var o = PolylineAnnotation(lineCoordinates: [here, target.coordinate])
      o.lineColor = StyleColor(.systemYellow)
      o.lineWidth = 4
      lines.append(o)
    }
    guideLine?.annotations = lines
  }

  // MARK: guidance

  private func mapItem(_ c: CLLocationCoordinate2D, _ name: String?, subtitle: String? = nil)
    -> MKMapItem
  {
    // The preview card showed the waypoint name as its title and again in
    // grey under it. The grey line is most likely the destination's address
    // line, which falls back to the name when the placemark has no address.
    // Give it [subtitle] (the straight-line distance) instead. Not yet
    // confirmed on a CarPlay screen.
    let placemark =
      subtitle.map { MKPlacemark(coordinate: c, addressDictionary: ["Street": $0]) }
      ?? MKPlacemark(coordinate: c)
    let i = MKMapItem(placemark: placemark)
    i.name = name
    return i
  }

  private func preview(_ t: CarTarget) {
    ic.popToRootTemplate(animated: true, completion: nil)
    let here = lastLocation ?? t.coordinate
    let dist = CarGeo.format(CarGeo.distance(here, t.coordinate), metric: snap.metric)
    let choice = CPRouteChoice(
      summaryVariants: ["\(dist) straight line"],
      additionalInformationVariants: ["Road, then off-road guidance", "Road + off-road"],
      selectionSummaryVariants: [dist])
    let trip = CPTrip(
      origin: mapItem(here, "Current Location"),
      destination: mapItem(t.coordinate, t.name, subtitle: "\(dist) straight line"),
      routeChoices: [choice])
    target = t
    self.trip = trip
    previewTarget = t
    previewUserMovedMap = false
    drawPreviewHighlight()
    framePreview()
    updateBarButtons()
    // The overview map button re-frames the vehicle and the waypoint; Cancel
    // is the leading bar button set by updateBarButtons.
    mapTemplate.showTripPreviews(
      [trip],
      textConfiguration: CPTripPreviewTextConfiguration(
        startButtonTitle: "Go", additionalRoutesButtonTitle: nil, overviewButtonTitle: nil))
  }

  /// Ring around the previewed waypoint so it stands out from the others.
  private func drawPreviewHighlight() {
    guard let t = previewTarget, session == nil else {
      previewPins?.annotations = []
      return
    }
    var ring = PointAnnotation(coordinate: t.coordinate)
    let img = previewRingImage()
    ring.image = .init(image: img, name: "preview-ring")
    ring.iconAnchor = .center
    previewPins?.annotations = [ring]
  }

  private func previewRingImage() -> UIImage {
    let size = CGSize(width: 64, height: 64)
    return UIGraphicsImageRenderer(size: size).image { ctx in
      let c = ctx.cgContext
      c.setFillColor(UIColor.systemCyan.withAlphaComponent(0.30).cgColor)
      c.fillEllipse(in: CGRect(origin: .zero, size: size).insetBy(dx: 3, dy: 3))
      c.setStrokeColor(UIColor.white.cgColor)
      c.setLineWidth(4)
      c.strokeEllipse(in: CGRect(origin: .zero, size: size).insetBy(dx: 4, dy: 4))
      c.setStrokeColor(UIColor.systemCyan.cgColor)
      c.setLineWidth(3)
      c.strokeEllipse(in: CGRect(origin: .zero, size: size).insetBy(dx: 8, dy: 8))
    }
  }

  /// Where the trip preview card covers the map.
  private enum PreviewCardSide { case left, right, bottom }

  /// Frames the vehicle and the previewed waypoint together in the part of
  /// the map the trip preview card leaves visible.
  /// Works out which side the trip preview card is on. CarPlay doesn't say,
  /// but on many systems the map's safe area shrinks to the part the panel
  /// leaves visible. Otherwise assume the leading side on wide screens (the
  /// card was on the left in the truck) and the bottom on tall screens.
  private func previewCardSide(safe: UIEdgeInsets, bounds b: CGRect) -> PreviewCardSide {
    let wide = b.width * 0.25
    let tall = b.height * 0.25
    if safe.left > wide, safe.left >= safe.right { return .left }
    if safe.right > wide, safe.right > safe.left { return .right }
    if safe.bottom > tall { return .bottom }
    if b.height > b.width { return .bottom }
    return mapVC.view.effectiveUserInterfaceLayoutDirection == .rightToLeft ? .right : .left
  }

  private func framePreview() {
    guard let t = previewTarget else { return }
    let b = mapVC.view.bounds.isEmpty ? window.bounds : mapVC.view.bounds
    let safe = mapVC.view.safeAreaInsets
    // Room for the ring drawn around the waypoint and its label.
    let margin: CGFloat = 44
    let top = max(70, safe.top + margin)
    var bottom = max(40, safe.bottom + margin)
    var left = max(40, safe.left + margin)
    // The map buttons sit on the trailing edge.
    var right = max(80, safe.right + margin)
    switch previewCardSide(safe: safe, bounds: b) {
    case .left:
      // In the truck photo the card reached a little past the middle of the map.
      left = max(left, b.width * 0.58 + margin)
    case .right:
      right = max(right, b.width * 0.58 + margin)
    case .bottom:
      bottom = max(bottom, b.height * 0.55 + margin)
    }
    previewNeedsVehicle = lastLocation == nil
    mapVC.frame(
      vehicle: lastLocation, target: t.coordinate,
      insets: UIEdgeInsets(top: top, left: left, bottom: bottom, right: right))
  }

  /// Leaves the preview: hides the card, clears the highlight and follows
  /// the vehicle again.
  private func cancelPreview() {
    guard previewTarget != nil else { return }
    previewTarget = nil
    previewUserMovedMap = false
    target = nil
    trip = nil
    if mapTemplate.isPanningInterfaceVisible {
      mapTemplate.dismissPanningInterface(animated: false)
    }
    mapTemplate.hideTripPreviews()
    drawPreviewHighlight()
    updateBarButtons()
    mapVC.follow()
  }

  func mapTemplate(
    _ mapTemplate: CPMapTemplate, selectedPreviewFor trip: CPTrip, using routeChoice: CPRouteChoice
  ) {
    if previewTarget != nil, !previewUserMovedMap { framePreview() }
  }

  func mapTemplate(_ mapTemplate: CPMapTemplate, startedTrip trip: CPTrip, using routeChoice: CPRouteChoice) {
    mapTemplate.hideTripPreviews()
    previewTarget = nil
    previewUserMovedMap = false
    sessionFromPhone = false
    drawPreviewHighlight()
    beginSession(trip)
  }

  private func beginSession(_ trip: CPTrip) {
    session = mapTemplate.startNavigationSession(for: trip)
    route = nil
    routeFresh = false
    stepIndex = 0
    pastRoadEnd = false
    routeInFlight = false
    nextRouteAttempt = .distantPast
    routeBackoff = 15
    updateBarButtons()
    // Fetches the road route now, or on the first GPS fix if there is none yet.
    if let here = lastLocation { onLocation(here) }
  }

  func mapTemplateDidCancelNavigation(_ mapTemplate: CPMapTemplate) {
    if session == nil, previewTarget != nil {
      cancelPreview()
      return
    }
    endNavigation()
  }

  // MARK: phone directions

  /// Mirrors the phone's in-app directions on CarPlay.
  private func applyPhoneDirections(_ pd: CarPhoneDirections) {
    if pd.active {
      let sameTrip = session != nil && sessionFromPhone && phoneTargetId == pd.id
      if sameTrip { return }
      if phoneTripDismissedId == pd.id { return }
      phoneTripDismissedId = nil
      startFromPhone(pd)
    } else {
      phoneTripDismissedId = nil
      if phoneDirectionsActive, session != nil, sessionFromPhone {
        endingFromPhone = true
        endNavigation()
        endingFromPhone = false
      }
      phoneDirectionsActive = false
      phoneTargetId = nil
    }
  }

  private func startFromPhone(_ pd: CarPhoneDirections) {
    if session != nil {
      // Switch trips without telling the phone its directions ended.
      endingFromPhone = true
      endNavigation()
      endingFromPhone = false
    }
    previewTarget = nil
    previewUserMovedMap = false
    if mapTemplate.isPanningInterfaceVisible {
      mapTemplate.dismissPanningInterface(animated: false)
    }
    drawPreviewHighlight()
    mapTemplate.hideTripPreviews()
    ic.popToRootTemplate(animated: true, completion: nil)
    let t = CarTarget(id: pd.id, name: pd.name, coordinate: pd.coordinate, isCamp: false)
    let here = lastLocation ?? t.coordinate
    let trip = CPTrip(
      origin: mapItem(here, "Current Location"),
      destination: mapItem(t.coordinate, t.name),
      routeChoices: [
        CPRouteChoice(
          summaryVariants: [t.name], additionalInformationVariants: ["From your iPhone"],
          selectionSummaryVariants: [t.name])
      ])
    target = t
    self.trip = trip
    sessionFromPhone = true
    phoneDirectionsActive = true
    phoneTargetId = pd.id
    beginSession(trip)
  }


  /// Whether to ask for a (new) road route now: none yet or off route,
  /// not past the road end, nothing in flight, and the backoff allows it.
  private func shouldFetchRoute(_ here: CLLocationCoordinate2D) -> Bool {
    guard target != nil, !pastRoadEnd, !routeInFlight, Date() >= nextRouteAttempt else {
      return false
    }
    guard let route, routeFresh else { return true }
    return CarGeo.distanceToLine(here, route.geometry) > 60
  }

  private func fetchRoute(from here: CLLocationCoordinate2D) {
    guard let target else { return }
    routeInFlight = true
    CarBridge.shared.requestRoute(targetId: target.id, from: here, to: target.coordinate) {
      [weak self] r, fresh in
      guard let self, self.target?.id == target.id else { return }
      self.routeInFlight = false
      if fresh, let r {
        self.route = r
        self.routeFresh = true
        self.stepIndex = 0
        // Throttle reroutes; the backoff resets once back on the route.
        self.nextRouteAttempt = Date().addingTimeInterval(self.routeBackoff)
        self.routeBackoff = min(self.routeBackoff * 2, 300)
      } else {
        // Failed / offline: keep (or adopt) the cached route, retry later.
        if self.route == nil, let r { self.route = r; self.stepIndex = 0 }
        self.nextRouteAttempt = Date().addingTimeInterval(self.routeBackoff)
        self.routeBackoff = min(self.routeBackoff * 2, 300)
      }
      self.lastManeuverKey = ""
      if let here = self.lastLocation { self.onLocation(here) }
    }
  }

  private func endNavigation() {
    let hadSession = session != nil
    let wasFromPhone = sessionFromPhone
    let endedPhoneId = phoneTargetId
    // Clear first: finishTrip may call back into the cancel delegate.
    let ending = session
    session = nil
    sessionFromPhone = false
    ending?.finishTrip()
    if previewTarget != nil {
      previewTarget = nil
      drawPreviewHighlight()
      mapVC.follow()
    }
    if hadSession, !endingFromPhone, wasFromPhone || CarBridge.shared.phoneDirections.active {
      if wasFromPhone { phoneTripDismissedId = endedPhoneId }
      CarBridge.shared.notifyNavigationEnded()
    }
    target = nil
    trip = nil
    route = nil
    routeFresh = false
    routeInFlight = false
    pastRoadEnd = false
    CarBridge.shared.cancelRouteRequests()
    mapTemplate.hideTripPreviews()
    guideLine?.annotations = []
    updateBarButtons()
  }

  private func symbolName(_ s: String) -> String {
    switch s {
    case "left": return "arrow.turn.up.left"
    case "right": return "arrow.turn.up.right"
    case "slight_left": return "arrow.up.left"
    case "slight_right": return "arrow.up.right"
    case "sharp_left": return "arrow.turn.down.left"
    case "sharp_right": return "arrow.turn.down.right"
    case "uturn": return "arrow.uturn.left"
    case "roundabout": return "arrow.triangle.turn.up.right.circle"
    case "arrive": return "flag.checkered"
    default: return "arrow.up"
    }
  }

  private func arrow(rotated deg: Double) -> UIImage {
    let base = UIImage(systemName: "location.north.fill", withConfiguration: UIImage.SymbolConfiguration(pointSize: 40)) ?? UIImage()
    let size = CGSize(width: 56, height: 56)
    return UIGraphicsImageRenderer(size: size).image { ctx in
      ctx.cgContext.translateBy(x: size.width / 2, y: size.height / 2)
      ctx.cgContext.rotate(by: CGFloat(deg * .pi / 180))
      base.withTintColor(.white).draw(in: CGRect(x: -20, y: -20, width: 40, height: 40))
    }
  }

  private func onLocation(_ here: CLLocationCoordinate2D) {
    guard let target, let session, let trip else { return }
    let toTarget = CarGeo.distance(here, target.coordinate)
    if toTarget < 25 {
      show(session, trip, key: "arrived", symbol: sf("flag.checkered"),
           text: "Arrived at \(target.name)", stepDist: 0, total: 0, time: 0)
      return
    }
    if let route, CarGeo.distanceToLine(here, route.geometry) <= 60 {
      routeBackoff = 15  // back on the route: reset the reroute backoff
    }
    if shouldFetchRoute(here) { fetchRoute(from: here) }
    if let route, !pastRoadEnd {
      while stepIndex < route.maneuvers.count - 1,
        CarGeo.distance(here, route.maneuvers[stepIndex].coordinate) < 30
      {
        stepIndex += 1
      }
      if CarGeo.distance(here, route.end) < 40 || stepIndex >= route.maneuvers.count {
        pastRoadEnd = true
        if route.offRoadMeters <= 50 {
          show(session, trip, key: "arrived", symbol: sf("flag.checkered"),
               text: "Arrived at \(target.name)", stepDist: 0, total: 0, time: 0)
          return
        }
      } else {
        let step = route.maneuvers[stepIndex]
        let toStep = CarGeo.distance(here, step.coordinate)
        // Same formula as carRemaining() in lib/services/car/car_directions.dart:
        // steps start at their maneuver, so we're on step k-1 approaching k.
        let ahead = route.maneuvers.dropFirst(stepIndex)
        let rest = ahead.reduce(0) { $0 + $1.distance }
        let total = toStep + rest + route.offRoadMeters
        var approach = 0.0
        if stepIndex > 0 {
          let prev = route.maneuvers[stepIndex - 1]
          if prev.distance > 0 { approach = prev.duration * min(1, toStep / prev.distance) }
        }
        let time = approach + ahead.reduce(0) { $0 + $1.duration } + route.offRoadMeters / 1.4
        let text = step.instruction.isEmpty ? step.road : step.instruction
        show(session, trip, key: "step-\(stepIndex)", symbol: sf(symbolName(step.symbol)),
             text: text, stepDist: toStep, total: total, time: time)
        drawGuide()
        return
      }
    }
    // Straight-line (off-road, no route or no network).
    let b = CarGeo.bearing(here, target.coordinate)
    let rel = (b - course + 360).truncatingRemainder(dividingBy: 360)
    let displayDist = toTarget >= 50 ? (toTarget / 10).rounded() * 10 : toTarget
    let formattedDist = CarGeo.format(displayDist, metric: snap.metric)
    let text = "Head \(CarGeo.compass(b)) · \(formattedDist) to \(target.name)"
    // Rebuild the maneuver when the arrow moves by ~20° or the displayed distance bucket changes.
    show(session, trip, key: "line-\(Int(rel / 20))-\(formattedDist)", symbol: arrow(rotated: rel),
         text: text, stepDist: toTarget, total: toTarget, time: toTarget / 1.4)
    drawGuide()
  }

  private func show(
    _ session: CPNavigationSession, _ trip: CPTrip, key: String, symbol: UIImage,
    text: String, stepDist: Double, total: Double, time: Double
  ) {
    func measure(_ m: Double) -> Measurement<UnitLength> {
      let clamped = max(0, m)
      if snap.metric {
        return clamped >= 1000
          ? Measurement(value: clamped / 1000, unit: .kilometers)
          : Measurement(value: clamped, unit: .meters)
      }
      let miles = clamped / 1609.344
      return miles >= 0.2
        ? Measurement(value: miles, unit: .miles)
        : Measurement(value: clamped * 3.28084, unit: .feet)
    }
    let stepEst = CPTravelEstimates(distanceRemaining: measure(stepDist), timeRemaining: 0)
    if key != lastManeuverKey || session.upcomingManeuvers.isEmpty {
      let m = CPManeuver()
      m.symbolImage = symbol
      m.instructionVariants = [text]
      m.initialTravelEstimates = stepEst
      session.upcomingManeuvers = [m]
      lastManeuverKey = key
    } else if let m = session.upcomingManeuvers.first {
      session.updateEstimates(stepEst, for: m)
    }
    mapTemplate.update(
      CPTravelEstimates(distanceRemaining: measure(total), timeRemaining: time),
      for: trip, with: .default)
  }

  // MARK: panning

  private func notePreviewMapMoved() {
    if previewTarget != nil, session == nil { previewUserMovedMap = true }
  }

  func mapTemplateDidShowPanningInterface(_ mapTemplate: CPMapTemplate) {
    panningInterfaceVisible = true
    updateBarButtons()
  }

  func mapTemplateDidBeginPanGesture(_ mapTemplate: CPMapTemplate) {
    notePreviewMapMoved()
    mapVC.dragBegan()
  }

  func mapTemplate(
    _ mapTemplate: CPMapTemplate, didUpdatePanGestureWithTranslation translation: CGPoint,
    velocity: CGPoint
  ) {
    notePreviewMapMoved()
    mapVC.dragChanged(translation: translation)
  }

  func mapTemplate(_ mapTemplate: CPMapTemplate, didEndPanGestureWithVelocity velocity: CGPoint) {
    mapVC.dragEnded()
  }

  func mapTemplate(_ mapTemplate: CPMapTemplate, panWith direction: CPMapTemplate.PanDirection) {
    notePreviewMapMoved()
    let step: CGFloat = 120
    var dx: CGFloat = 0, dy: CGFloat = 0
    if direction.contains(.left) { dx -= step }
    if direction.contains(.right) { dx += step }
    if direction.contains(.up) { dy -= step }
    if direction.contains(.down) { dy += step }
    mapVC.pan(dx: dx, dy: dy)
  }

  func mapTemplateDidDismissPanningInterface(_ mapTemplate: CPMapTemplate) {
    panningInterfaceVisible = false
    updateBarButtons()
  }
}
