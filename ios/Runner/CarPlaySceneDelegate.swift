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
  /// Called when the map view changes size (different CarPlay screen size).
  var onLayoutChange: (() -> Void)?
  private var lastLayoutSize: CGSize = .zero
  /// Screen point of the camera centre when a drag gesture began.
  private var dragAnchor: CGPoint?
  /// Camera padding when the drag began, kept while dragging so the map
  /// doesn't jump (the preview framing pads the map away from the card).
  private var dragPadding: UIEdgeInsets = .zero

  override func viewSafeAreaInsetsDidChange() {
    super.viewSafeAreaInsetsDidChange()
    onSafeAreaChange?()
  }

  override func viewDidLayoutSubviews() {
    super.viewDidLayoutSubviews()
    if view.bounds.size != lastLayoutSize {
      lastLayoutSize = view.bounds.size
      onLayoutChange?()
    }
  }

  /// Where the camera centre is drawn on screen. With camera padding (the
  /// preview framing) this is not the middle of the view.
  private func cameraCenterPoint(_ mv: MapView) -> CGPoint {
    let p = mv.mapboxMap.point(for: mv.mapboxMap.cameraState.center)
    // point(for:) returns (-1, -1) when the coordinate is off screen.
    if p.x < 0 || p.y < 0 || !p.x.isFinite || !p.y.isFinite {
      return CGPoint(x: mv.bounds.midX, y: mv.bounds.midY)
    }
    return p
  }

  func dragBegan() {
    guard let mv = mapView else { return }
    following = false
    mv.viewport.idle()
    // Anchor on the camera centre as drawn, not the view centre: the old
    // anchor made the first drag update jump the map by the padding offset.
    dragAnchor = cameraCenterPoint(mv)
    dragPadding = mv.mapboxMap.cameraState.padding
  }

  /// Moves the map with the finger: [translation] is the total drag since
  /// the gesture began.
  func dragChanged(translation: CGPoint) {
    guard let mv = mapView else { return }
    if dragAnchor == nil { dragBegan() }
    guard let a = dragAnchor else { return }
    let c = CGPoint(x: a.x - translation.x, y: a.y - translation.y)
    mv.mapboxMap.setCamera(
      to: CameraOptions(center: mv.mapboxMap.coordinate(for: c), padding: dragPadding))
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

  /// Follows the vehicle. [padding] shifts where the vehicle is drawn (the
  /// guidance placement beside the directions card); nil centres it.
  func follow(padding: UIEdgeInsets? = nil) {
    guard let mv = mapView else { return }
    following = true
    mv.viewport.transition(
      to: mv.viewport.makeFollowPuckViewportState(
        options: FollowPuckViewportStateOptions(
          padding: padding, zoom: 15, bearing: .course, pitch: 0)))
  }

  /// True while the camera follows the vehicle (cleared when the user pans
  /// or zooms, or the preview framing takes over).
  private(set) var following = true

  /// Frames the map so the vehicle and [target] are both visible: zooms out
  /// for a far waypoint, in for a close one. [insets] keep both points clear
  /// of the CarPlay bars and the trip preview card.
  func frame(vehicle: CLLocationCoordinate2D?, target: CLLocationCoordinate2D, insets: UIEdgeInsets) {
    guard let mv = mapView else { return }
    following = false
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
    following = false
    // Stop following the vehicle first: the follow-puck state keeps zoom 15,
    // so it zoomed straight back in after every zoom out. Following resumes
    // with the recenter button.
    mv.viewport.idle()
    mv.camera.ease(
      to: CameraOptions(zoom: mv.mapboxMap.cameraState.zoom + delta), duration: 0.3)
  }

  func pan(dx: CGFloat, dy: CGFloat) {
    guard let mv = mapView else { return }
    following = false
    mv.viewport.idle()
    let centre = cameraCenterPoint(mv)
    let c = CGPoint(x: centre.x + dx, y: centre.y + dy)
    mv.camera.ease(
      to: CameraOptions(
        center: mv.mapboxMap.coordinate(for: c), padding: mv.mapboxMap.cameraState.padding),
      duration: 0.3)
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
  private var trackLine: PolylineAnnotationManager?
  private var guideLine: PolylineAnnotationManager?
  private var recordingRequestInFlight = false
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
  /// Earliest time for the next Directions request (backoff 5 s .. 60 s).
  private var nextRouteAttempt = Date.distantPast
  private var lastManeuverKey = ""
  /// Guidance camera: the vehicle is placed beside the directions card when
  /// directions start and when recenter is pressed, and keeps following
  /// there until the user pans or zooms away. Never snaps back by itself.
  private var guidanceFollow = false
  private var guidancePadding = UIEdgeInsets.zero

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
      guard let self else { return }
      if self.session != nil {
        self.refreshGuidancePlacement()
        return
      }
      guard self.previewTarget != nil, !self.previewUserMovedMap else { return }
      self.framePreview()
    }
    mapVC.onLayoutChange = { [weak self] in
      guard let self, self.session != nil else { return }
      self.refreshGuidancePlacement()
    }
    mapTemplate.mapDelegate = self
    mapTemplate.automaticallyHidesNavigationBar = false
    configureButtons()
    ic.setRootTemplate(mapTemplate, animated: false) { ok, err in
      if !ok { NSLog("Atlix CarPlay: setRootTemplate failed: %@", err?.localizedDescription ?? "unknown") }
    }
    if let mv = mapVC.mapView {
      pins = mv.annotations.makePointAnnotationManager(id: "car-pins")
      previewPins = mv.annotations.makePointAnnotationManager(id: "car-preview")
      routeLines = mv.annotations.makePolylineAnnotationManager(id: "car-routes")
      trackLine = mv.annotations.makePolylineAnnotationManager(id: "car-track")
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
        if self.previewTarget != nil, self.session == nil, self.previewRoute == nil,
          self.previewStraightReason == nil
        {
          self.fetchPreviewRoute()
        }
        self.onLocation(l.coordinate)
        self.updatePreviewEstimates()
      }.store(in: &mapVC.cancelables)
    }
    observerId = CarBridge.shared.observe { [weak self] _, staticChanged in
      if staticChanged {
        self?.refresh()
      } else {
        self?.updateBarButtons()
        self?.drawRecordedTrack()
      }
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
    previewRouteSeq += 1
    previewHandedOver = false
    CarBridge.shared.cancelRouteRequests()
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
    let recenter = CPMapButton { [weak self] _ in self?.recenterTapped() }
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
    let recenter = CPMapButton { [weak self] _ in self?.recenterTapped() }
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
    let trackBtn = CPBarButton(title: recording ? "Stop Tracking" : "Start Tracking") { [weak self] _ in
      self?.toggleRecording(stop: recording)
    }
    mapTemplate.trailingNavigationBarButtons = [trackBtn]
  }

  private func toggleRecording(stop: Bool) {
    guard !recordingRequestInFlight else { return }
    recordingRequestInFlight = true
    CarBridge.shared.setRecording(!stop) { [weak self] reply in
      guard let self else { return }
      self.recordingRequestInFlight = false
      self.updateBarButtons()
      self.drawRecordedTrack()
      switch reply {
      case .ok:
        if stop {
          self.alert("Tracking stopped. Save it on your phone when you're parked.")
        } else {
          self.alert("Tracking started.", autoDismissAfter: 2.5)
        }
      case .error(_, let message):
        self.alert(message)
      }
    }
  }

  private func alert(_ text: String, autoDismissAfter: TimeInterval? = nil) {
    let a = CPAlertTemplate(
      titleVariants: [text],
      actions: [
        CPAlertAction(title: "OK", style: .cancel) { [weak self] _ in
          self?.ic.dismissTemplate(animated: true) { ok, err in
            if !ok { NSLog("Atlix CarPlay: dismissTemplate failed: %@", err?.localizedDescription ?? "unknown") }
          }
        }
      ])
    let present: () -> Void = { [weak self] in
      guard let self else { return }
      self.ic.presentTemplate(a, animated: true) { [weak self] ok, err in
        if !ok {
          NSLog("Atlix CarPlay: presentTemplate failed: %@", err?.localizedDescription ?? "unknown")
          return
        }
        if let delay = autoDismissAfter {
          DispatchQueue.main.asyncAfter(deadline: .now() + delay) { [weak self] in
            guard let self, self.ic.presentedTemplate === a else { return }
            self.ic.dismissTemplate(animated: true) { ok, err in
              if !ok { NSLog("Atlix CarPlay: auto-dismiss failed: %@", err?.localizedDescription ?? "unknown") }
            }
          }
        }
      }
    }
    // Presenting while an alert is already up fails; with no completion
    // handler CarPlay would throw and abort the app.
    if ic.presentedTemplate != nil {
      ic.dismissTemplate(animated: false) { ok, err in
        if !ok { NSLog("Atlix CarPlay: dismissTemplate before present failed: %@", err?.localizedDescription ?? "unknown") }
        present()
      }
      return
    }
    present()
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
      let item = CPListItem(
        text: w.name, detailText: detail, image: listPinImage(typeId: w.typeId, colorHex: w.colorHex))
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
    // Pushing the list while it is already on top fails.
    if ic.topTemplate is CPListTemplate { return }
    ic.pushTemplate(list, animated: true) { ok, err in
      if !ok { NSLog("Atlix CarPlay: pushTemplate failed: %@", err?.localizedDescription ?? "unknown") }
    }
  }

  // MARK: annotations

  /// The app's waypoint pin, scaled to fit a CarPlay list row image.
  private func listPinImage(typeId: String, colorHex: String) -> UIImage {
    let pin = CarWaypointPin.pin(typeId: typeId, colorHex: colorHex).image
    let side: CGFloat = 40
    let k = side / CarWaypointPin.logicalHeight
    let size = CGSize(width: side, height: side)
    let format = UIGraphicsImageRendererFormat()
    format.scale = 2
    return UIGraphicsImageRenderer(size: size, format: format).image { _ in
      let w = CarWaypointPin.logicalWidth * k
      pin.draw(in: CGRect(x: (side - w) / 2, y: 0, width: w, height: side))
    }
  }

  /// Point annotation showing the app's waypoint pin for [typeId].
  private func waypointAnnotation(
    coordinate: CLLocationCoordinate2D, typeId: String, colorHex: String?, name: String
  ) -> PointAnnotation {
    var a = PointAnnotation(coordinate: coordinate)
    let pin = CarWaypointPin.pin(typeId: typeId, colorHex: colorHex)
    a.image = .init(image: pin.image, name: pin.name)
    a.iconAnchor = .bottom
    a.iconSize = CarWaypointPin.mapIconSize
    a.textField = name
    a.textSize = 12
    a.textOffset = [0, 0.6]
    a.textAnchor = .top
    a.textColor = StyleColor(.white)
    a.textHaloColor = StyleColor(.black)
    a.textHaloWidth = 1
    return a
  }

  private func refresh() {
    updateBarButtons()
    var anns: [PointAnnotation] = []
    for w in snap.waypoints {
      anns.append(
        waypointAnnotation(
          coordinate: w.coordinate, typeId: w.typeId, colorHex: w.colorHex, name: w.name))
    }
    if let camp = snap.camp {
      // Back to Truck / Camp: the app's truck or camp waypoint pin.
      anns.append(
        waypointAnnotation(
          coordinate: camp.coordinate, typeId: snap.campKind == "camp" ? "camp" : "truck",
          colorHex: nil, name: camp.name))
    }
    pins?.annotations = anns
    drawPreviewHighlight()
    routeLines?.annotations = snap.routes.filter { $0.count > 1 }.map {
      var l = PolylineAnnotation(lineCoordinates: $0)
      l.lineColor = StyleColor(.systemOrange)
      l.lineWidth = 4
      return l
    }
    drawRecordedTrack()
  }

  private func drawRecordedTrack() {
    guard snap.recordingTrack.count > 1 else {
      trackLine?.annotations = []
      return
    }
    var line = PolylineAnnotation(lineCoordinates: snap.recordingTrack)
    line.lineColor = StyleColor(.systemGreen)
    line.lineWidth = 5
    trackLine?.annotations = [line]
  }

  private func drawGuide() {
    guard let here = lastLocation, let target else {
      guideLine?.annotations = []
      return
    }
    var lines: [PolylineAnnotation] = []
    if let route, !pastRoadEnd {
      // Hide the part of the route already driven: draw from the vehicle's
      // snapped position to the end (whole route while off route).
      let ahead = CarGuidanceView.remainingRoute(from: here, line: route.geometry)
      // At the very end of the road nothing is left ahead; skip the blue
      // line but still draw the off-road leg below.
      if ahead.count >= 2 {
        var l = PolylineAnnotation(lineCoordinates: ahead)
        l.lineColor = StyleColor(.systemBlue)
        l.lineWidth = 7
        lines.append(l)
      }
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
    // Fallback for iOS before 26.4 (see previewTrip). On iOS 26+ CarPlay
    // reads MKMapItem.address, which the deprecated placemark address does
    // not fill, so the grey line fell back to the name.
    let placemark =
      subtitle.map { MKPlacemark(coordinate: c, addressDictionary: ["Street": $0]) }
      ?? MKPlacemark(coordinate: c)
    let i = MKMapItem(placemark: placemark)
    i.name = name
    return i
  }

  /// Trip for the Go card. On iOS 26.4+ the destination is a
  /// CPNavigationWaypoint with an explicit address line (the waypoint type,
  /// e.g. "Stand"), so the grey line under the title no longer repeats the
  /// name. Older systems keep the MKMapItem path.
  private func previewTrip(
    from here: CLLocationCoordinate2D, to t: CarTarget, address: String, choice: CPRouteChoice
  ) -> CPTrip {
    if #available(iOS 26.4, *) {
      let origin = CPNavigationWaypoint(
        centerPoint: CPLocationCoordinate3D(latitude: here.latitude, longitude: here.longitude, altitude: 0),
        locationThreshold: nil, nameVariants: ["Current Location"], addressVariants: [],
        entryPoints: [], timeZone: nil)
      let destination = CPNavigationWaypoint(
        centerPoint: CPLocationCoordinate3D(
          latitude: t.coordinate.latitude, longitude: t.coordinate.longitude, altitude: 0),
        locationThreshold: nil, nameVariants: [t.name], addressVariants: [address],
        entryPoints: [], timeZone: nil)
      return CPTrip(originWaypoint: origin, destinationWaypoint: destination, routeChoices: [choice])
    }
    if #available(iOS 26.0, *) {
      let origin = MKMapItem(
        location: CLLocation(latitude: here.latitude, longitude: here.longitude), address: nil)
      origin.name = "Current Location"
      let destination = MKMapItem(
        location: CLLocation(latitude: t.coordinate.latitude, longitude: t.coordinate.longitude),
        address: MKAddress(fullAddress: address, shortAddress: address))
      destination.name = t.name
      return CPTrip(origin: origin, destination: destination, routeChoices: [choice])
    }
    return CPTrip(
      origin: mapItem(here, "Current Location"),
      destination: mapItem(t.coordinate, t.name, subtitle: address),
      routeChoices: [choice])
  }

  /// Grey line under the destination name on the Go card: the waypoint type
  /// ("Stand", "Blind", ...), or "Truck" / "Camp" for Back to Truck / Camp.
  /// Never the name itself.
  private func previewAddress(_ t: CarTarget) -> String {
    if t.isCamp { return CarPlayPreviewCard.campAddress(kind: snap.campKind, name: t.name) }
    let type = snap.waypoints.first(where: { $0.id == t.id })?.type ?? ""
    return CarPlayPreviewCard.address(type: type, name: t.name)
  }

  /// Travel estimates for the Go card. Without them CarPlay leaves the
  /// estimates row empty (a lone separator dot) and keeps its space blank.
  /// Uses the road route when one for this target is already known,
  /// otherwise the straight-line distance with an unknown time ("--").
  private func previewEstimates(_ t: CarTarget) -> CPTravelEstimates {
    let knownRoute = previewStraightReason != nil
      ? nil : (previewRoute ?? route).flatMap { $0.targetId == t.id ? $0 : nil }
    let e = CarPlayPreviewCard.estimates(
      straightLineMeters: lastLocation.map { CarGeo.distance($0, t.coordinate) },
      routeMeters: knownRoute?.distance, routeSeconds: knownRoute?.duration,
      offRoadMeters: knownRoute?.offRoadMeters, metric: snap.metric)
    return CPTravelEstimates(distanceRemaining: e.distance, timeRemaining: e.time)
  }

  /// Sends the preview estimates to the Go card (after showing it and on
  /// each location update while it is showing).
  private func updatePreviewEstimates() {
    guard let t = previewTarget, let trip, session == nil else { return }
    mapTemplate.updateEstimates(previewEstimates(t), for: trip)
  }

  private func preview(_ t: CarTarget) {
    popToRootIfNeeded()
    let here = lastLocation ?? t.coordinate
    let dist = CarGeo.format(CarGeo.distance(here, t.coordinate), metric: snap.metric)
    let choice = CPRouteChoice(
      summaryVariants: CarPlayPreviewCard.summaryVariants(distance: dist),
      additionalInformationVariants: CarPlayPreviewCard.noteVariants,
      selectionSummaryVariants: [dist])
    let trip = previewTrip(
      from: here, to: t, address: previewAddress(t), choice: choice)
    target = t
    self.trip = trip
    previewTarget = t
    previewUserMovedMap = false
    drawPreviewHighlight()
    framePreview()
    updateBarButtons()
    let hadPendingPreview = previewRouteInFlight
    previewRoute = nil
    previewRouteFresh = false
    previewStraightReason = nil
    previewRouteSeq += 1
    previewRouteInFlight = false
    previewPendingTarget = nil
    previewHandedOver = false
    previewRouteRetryAt = .distantPast
    guideLine?.annotations = []
    if hadPendingPreview, session == nil {
      CarBridge.shared.cancelRouteRequests()
    }
    // Show the card first: a detached Flutter bridge answers synchronously
    // with its cached route and updates the card right away.
    // The overview map button re-frames the vehicle and the waypoint; Cancel
    // is the leading bar button set by updateBarButtons.
    mapTemplate.showTripPreviews(
      [trip],
      textConfiguration: CPTripPreviewTextConfiguration(
        startButtonTitle: "Go", additionalRoutesButtonTitle: nil, overviewButtonTitle: nil))
    fetchPreviewRoute()
    updatePreviewEstimates()
  }

  /// Road route for the previewed waypoint, requested when the preview opens.
  /// Picking a waypoint used to make no route request at all, so the preview
  /// only ever had the straight-line distance.
  private var previewRoute: CarRouteData?
  private var previewRouteFresh = false
  private var previewStraightReason: String?
  private var previewRouteSeq = 0
  private var previewRouteInFlight = false
  private var previewPendingTarget: CarTarget?
  /// Go was pressed while the preview route was loading; that same request
  /// now supplies active guidance instead of sending a duplicate.
  private var previewHandedOver = false
  private var previewRouteRetryAt = Date.distantPast

  private func sameTarget(_ a: CarTarget?, _ b: CarTarget?) -> Bool {
    guard let a, let b else { return false }
    return a.id == b.id && a.coordinate.latitude == b.coordinate.latitude
      && a.coordinate.longitude == b.coordinate.longitude
  }

  private func fetchPreviewRoute() {
    guard let t = previewTarget, session == nil, let here = lastLocation,
      !previewRouteInFlight, Date() >= previewRouteRetryAt
    else { return }
    previewRouteInFlight = true
    previewPendingTarget = t
    previewRouteSeq += 1
    let seq = previewRouteSeq
    CarBridge.shared.requestRoute(targetId: t.id, from: here, to: t.coordinate) {
      [weak self] r, fresh in
      guard let self, seq == self.previewRouteSeq else { return }
      if self.previewHandedOver {
        self.previewHandedOver = false
        self.previewRouteInFlight = false
        self.previewPendingTarget = nil
        guard self.session != nil, self.sameTarget(self.target, t) else { return }
        self.applyGuidanceRoute(r, fresh: fresh)
        return
      }
      guard self.sameTarget(self.previewTarget, t), self.session == nil else { return }
      self.previewRouteInFlight = false
      self.previewPendingTarget = nil
      if let r, r.straightLineReason == nil, !r.geometry.isEmpty {
        self.previewRoute = r
        self.previewRouteFresh = fresh
        self.previewStraightReason = nil
      } else {
        self.previewRouteFresh = false
        let status = CarBridge.shared.straightLineStatus
        self.previewStraightReason = status?.targetId == t.id ? status?.reason : nil
        // Nothing usable yet (channel failure, timeout): try again later.
        if self.previewStraightReason == nil {
          self.previewRouteRetryAt = Date().addingTimeInterval(10)
        }
      }
      self.drawPreviewRoute()
      self.updatePreviewRouteChoice()
    }
  }

  /// Draws the preview's road route (blue) and off-road leg (yellow), or the
  /// straight line only when Flutter said no road route can be shown.
  private func drawPreviewRoute() {
    guard let t = previewTarget, session == nil else { return }
    var lines: [PolylineAnnotation] = []
    if let r = previewRoute, r.geometry.count >= 2 {
      var l = PolylineAnnotation(lineCoordinates: r.geometry)
      l.lineColor = StyleColor(.systemBlue)
      l.lineWidth = 7
      lines.append(l)
      if r.offRoadMeters > 50 {
        var o = PolylineAnnotation(lineCoordinates: [r.end, t.coordinate])
        o.lineColor = StyleColor(.systemYellow)
        o.lineWidth = 3
        lines.append(o)
      }
    } else if previewStraightReason != nil, let here = lastLocation {
      var o = PolylineAnnotation(lineCoordinates: [here, t.coordinate])
      o.lineColor = StyleColor(.systemYellow)
      o.lineWidth = 4
      lines.append(o)
    }
    guideLine?.annotations = lines
  }

  /// Go card summary: the road distance when a road route is known, the
  /// straight-line distance only when no road route exists, and the plain
  /// distance while the route is loading.
  private func updatePreviewRouteChoice() {
    guard let t = previewTarget, session == nil, self.trip != nil else { return }
    guard previewRoute != nil || previewStraightReason != nil else { return }
    let here = lastLocation ?? t.coordinate
    let straight = CarGeo.format(CarGeo.distance(here, t.coordinate), metric: snap.metric)
    var summary = [straight]
    var notes = CarPlayPreviewCard.noteVariants
    var selected = straight
    if let r = previewRoute {
      let off = r.offRoadMeters > 50 ? r.offRoadMeters : 0
      let road = CarGeo.format(r.distance + off, metric: snap.metric)
      let time = CarPlayPreviewCard.duration(r.duration + off / 1.4)
      summary = ["\(road) · \(time)", road]
      selected = road
    } else if let why = previewStraightReason {
      summary = ["\(straight) straight line", straight]
      notes = CarPlayPreviewCard.straightLineNotes(reason: why)
    }
    let choice = CPRouteChoice(
      summaryVariants: summary,
      additionalInformationVariants: notes,
      selectionSummaryVariants: [selected])
    // CPTrip.routeChoices is read-only: rebuild the trip with the same #115 layout.
    let updated = previewTrip(from: here, to: t, address: previewAddress(t), choice: choice)
    self.trip = updated
    mapTemplate.showTripPreviews(
      [updated],
      textConfiguration: CPTripPreviewTextConfiguration(
        startButtonTitle: "Go", additionalRoutesButtonTitle: nil, overviewButtonTitle: nil))
    updatePreviewEstimates()
  }

  /// The previewed waypoint, drawn with the app's own waypoint pin (type
  /// glyph and colour), a little larger than the other pins so it stands
  /// out. It used to be a cyan ring on top of the pin.
  private func drawPreviewHighlight() {
    guard let t = previewTarget, session == nil else {
      previewPins?.annotations = []
      return
    }
    let typeId: String
    let colorHex: String?
    if t.isCamp {
      typeId = snap.campKind == "camp" ? "camp" : "truck"
      colorHex = nil
    } else if let w = snap.waypoints.first(where: { $0.id == t.id }) {
      typeId = w.typeId
      colorHex = w.colorHex
    } else {
      typeId = "location"
      colorHex = nil
    }
    // No label: the waypoint's own annotation underneath already has one.
    var a = waypointAnnotation(coordinate: t.coordinate, typeId: typeId, colorHex: colorHex, name: "")
    a.textField = nil
    a.iconSize = CarWaypointPin.mapIconSize * 1.25
    previewPins?.annotations = [a]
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
    previewRoute = nil
    previewRouteFresh = false
    previewStraightReason = nil
    previewRouteSeq += 1
    if previewRouteInFlight, session == nil {
      CarBridge.shared.cancelRouteRequests()
    }
    previewRouteInFlight = false
    previewPendingTarget = nil
    guideLine?.annotations = []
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
    beginSession(trip, reusePreviewRequest: true)
  }

  private func beginSession(_ trip: CPTrip, reusePreviewRequest: Bool = false) {
    session = mapTemplate.startNavigationSession(for: trip)
    let preloaded = previewRoute.flatMap { $0.targetId == target?.id ? $0 : nil }
    let handedOver = reusePreviewRequest && preloaded == nil && previewRouteInFlight
      && sameTarget(previewPendingTarget, target)
    previewRoute = nil
    route = preloaded
    // A cached preview route stays not fresh, so guidance retries for a new one.
    routeFresh = preloaded != nil && previewRouteFresh
    previewRouteFresh = false
    previewStraightReason = nil
    previewHandedOver = handedOver
    if !handedOver {
      if previewRouteInFlight { CarBridge.shared.cancelRouteRequests() }
      previewRouteSeq += 1
      previewRouteInFlight = false
      previewPendingTarget = nil
    }
    stepIndex = 0
    pastRoadEnd = false
    routeInFlight = handedOver
    nextRouteAttempt = .distantPast
    resetRerouteTracking()
    updateBarButtons()
    placeVehicleForGuidance()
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

  /// Pops back to the map (root) template, but only when something is
  /// pushed on top of it. CarPlay reports "No templates were available to be
  /// popped" when the map is already the top template, and when no completion
  /// handler is passed that error is thrown as an NSException that aborts the
  /// whole app, phone UI included. Starting directions on the phone while
  /// CarPlay showed the map hit exactly this.
  private func popToRootIfNeeded() {
    guard CarPlayTemplateStack.shouldPopToRoot(templateCount: ic.templates.count) else { return }
    ic.popToRootTemplate(animated: true) { ok, err in
      if !ok { NSLog("Atlix CarPlay: popToRootTemplate failed: %@", err?.localizedDescription ?? "unknown") }
    }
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
    popToRootIfNeeded()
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


  // Reroute tracking (same rules as WaypointDirectionsCubit on the phone).
  private var offRouteFixes = 0
  private var wrongWayFixes = 0
  private var recentFixes: [(coord: CLLocationCoordinate2D, along: Double, at: Date)] = []
  private var prevFix: CLLocationCoordinate2D?
  private var backoffIndex = 0
  private let rerouteBackoffSteps: [TimeInterval] = [5, 10, 20, 40, 60]
  private var rerouteInFlightIsReroute = false
  private var rerouteFailed = false
  private var wrongWayNow = false

  private func resetRerouteTracking() {
    offRouteFixes = 0
    wrongWayFixes = 0
    recentFixes = []
    prevFix = nil
    backoffIndex = 0
    rerouteFailed = false
    wrongWayNow = false
  }

  /// Wrong-way while on the route line: heading opposite the route direction
  /// for 3 moving fixes, or along-route progress dropping >= 30 m over ~10 s.
  private func updateWrongWay(_ here: CLLocationCoordinate2D, _ route: CarRouteData) -> Bool {
    let proj = CarGeo.project(here, route.geometry)
    let onLine = proj.distance <= 60
    if let prev = prevFix, CarGeo.distance(prev, here) >= 5 {
      let heading = CarGeo.bearing(prev, here)
      let wrong = onLine && CarGeo.bearingDifference(heading, proj.segmentBearing) >= 120
      wrongWayFixes = wrong ? wrongWayFixes + 1 : 0
    }
    if let prev = prevFix {
      if CarGeo.distance(prev, here) >= 1 { prevFix = here }
    } else {
      prevFix = here
    }
    let now = Date()
    if onLine {
      recentFixes.append((here, proj.along, now))
    } else {
      recentFixes = []
      wrongWayFixes = 0
    }
    recentFixes.removeAll { now.timeIntervalSince($0.at) > 20 }
    var dropping = false
    for f in recentFixes {
      let age = now.timeIntervalSince(f.at)
      if age >= 8 && age <= 15 {
        if f.along - proj.along >= 30 { dropping = true }
        break
      }
    }
    return wrongWayFixes >= 3 || dropping
  }

  /// Whether to ask for a (new) road route now: none yet, off route for 3
  /// fixes, or driving the wrong way; nothing in flight and the backoff
  /// allows it. Being past the road end no longer blocks rerouting unless
  /// the driver is still near the road end.
  private func shouldFetchRoute(_ here: CLLocationCoordinate2D) -> Bool {
    guard target != nil, !routeInFlight, Date() >= nextRouteAttempt else {
      return false
    }
    guard let route, routeFresh else { return true }
    if pastRoadEnd && CarGeo.distance(here, route.end) < 100 { return false }
    if CarGeo.distance(here, target!.coordinate) < 25 { return false }
    let off = CarGeo.distanceToLine(here, route.geometry) > 60
    offRouteFixes = off ? offRouteFixes + 1 : 0
    return offRouteFixes >= 3 || wrongWayNow
  }

  private func scheduleRetry() {
    let delay = rerouteBackoffSteps[min(backoffIndex, rerouteBackoffSteps.count - 1)]
    backoffIndex += 1
    nextRouteAttempt = Date().addingTimeInterval(delay)
  }

  private func fetchRoute(from here: CLLocationCoordinate2D) {
    guard let target else { return }
    routeInFlight = true
    rerouteInFlightIsReroute = route != nil && routeFresh
    if rerouteInFlightIsReroute { lastManeuverKey = "" }
    CarBridge.shared.requestRoute(targetId: target.id, from: here, to: target.coordinate) {
      [weak self] r, fresh in
      guard let self, self.target?.id == target.id else { return }
      self.applyGuidanceRoute(r, fresh: fresh)
    }
  }

  private func applyGuidanceRoute(_ r: CarRouteData?, fresh: Bool) {
      self.routeInFlight = false
      if fresh, let r {
        self.route = r
        self.routeFresh = true
        self.stepIndex = 0
        self.pastRoadEnd = false
        self.rerouteFailed = false
        self.offRouteFixes = 0
        self.wrongWayFixes = 0
        self.recentFixes = []
        self.backoffIndex = 0
        // At least 15 s between successful reroutes (avoids route churn).
        self.nextRouteAttempt = Date().addingTimeInterval(15)
      } else {
        // Failed / offline: keep (or adopt) the cached route, retry later.
        if self.route == nil, let r { self.route = r; self.stepIndex = 0 }
        if self.rerouteInFlightIsReroute { self.rerouteFailed = true }
        self.scheduleRetry()
      }
      self.lastManeuverKey = ""
      if let here = self.lastLocation { self.onLocation(here) }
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
    previewRouteSeq += 1
    previewRoute = nil
    previewRouteFresh = false
    previewStraightReason = nil
    previewRouteInFlight = false
    previewPendingTarget = nil
    previewHandedOver = false
    CarBridge.shared.cancelRouteRequests()
    mapTemplate.hideTripPreviews()
    guideLine?.annotations = []
    if guidanceFollow, mapVC.following { mapVC.follow() }
    guidanceFollow = false
    guidancePadding = .zero
    updateBarButtons()
  }

  // MARK: guidance camera placement

  private func computeGuidancePadding() -> UIEdgeInsets {
    let b = mapVC.view.bounds.isEmpty ? window.bounds : mapVC.view.bounds
    let safe = mapVC.view.safeAreaInsets
    let p = CarGuidanceView.guidancePadding(
      width: b.width, height: b.height,
      safeTop: safe.top, safeLeft: safe.left, safeBottom: safe.bottom, safeRight: safe.right,
      rtl: mapVC.view.effectiveUserInterfaceLayoutDirection == .rightToLeft)
    return UIEdgeInsets(top: p.top, left: p.left, bottom: p.bottom, right: p.right)
  }

  /// Directions started (or recenter pressed): follow the vehicle placed in
  /// the open map area beside the directions card.
  private func placeVehicleForGuidance() {
    guidancePadding = computeGuidancePadding()
    guidanceFollow = true
    mapVC.follow(padding: guidancePadding)
  }

  private func recenterTapped() {
    if session != nil {
      placeVehicleForGuidance()
    } else {
      mapVC.follow()
    }
  }

  /// Safe area or screen size changed during guidance. Re-place the vehicle
  /// only while it is still following in the guidance placement; if the user
  /// panned or zoomed away, leave the map where they put it.
  private func refreshGuidancePlacement() {
    guard guidanceFollow, mapVC.following else { return }
    let p = computeGuidancePadding()
    guard p != guidancePadding else { return }
    guidancePadding = p
    mapVC.follow(padding: p)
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
      drawGuide()
      return
    }
    if let route, routeFresh, !pastRoadEnd {
      wrongWayNow = updateWrongWay(here, route)
    } else {
      wrongWayNow = false
    }
    if let route, CarGeo.distanceToLine(here, route.geometry) <= 60, !wrongWayNow {
      backoffIndex = 0  // back on the route: reset the reroute backoff
      rerouteFailed = false
    }
    if shouldFetchRoute(here) { fetchRoute(from: here) }
    if let route {
      let proj = CarGeo.project(here, route.geometry)
      let onRoute = proj.distance <= 60
      // pastRoadEnd is recomputed every fix: leaving the road end area
      // returns to road guidance and allows rerouting again.
      pastRoadEnd = false
      // Advance only by progress along the route (later leg), never just
      // because the car passed near a maneuver.
      if onRoute && route.maneuvers.count > 1 {
        if stepIndex == 0 { stepIndex = 1 }
        while stepIndex < route.maneuvers.count - 1 {
          let mp = CarGeo.project(route.maneuvers[stepIndex].coordinate, route.geometry)
          let later =
            proj.segmentIndex > mp.segmentIndex
            || (proj.segmentIndex == mp.segmentIndex && proj.along > mp.along + 30)
          if proj.along > mp.along + 5 && later { stepIndex += 1 } else { break }
        }
        while stepIndex > 1 {
          let pp = CarGeo.project(route.maneuvers[stepIndex - 1].coordinate, route.geometry)
          if proj.along < pp.along - 10 && proj.segmentIndex <= pp.segmentIndex {
            stepIndex -= 1
          } else {
            break
          }
        }
      }
      stepIndex = min(stepIndex, max(0, route.maneuvers.count - 1))
      let toRoadEnd = CarGeo.distance(here, route.end)
      let nearRoadEnd =
        toRoadEnd < 100
        && proj.along >= CarGeo.polylineLength(route.geometry) - 200
      if nearRoadEnd {
        if route.offRoadMeters <= 50 {
          if toRoadEnd < 40 && onRoute {
            pastRoadEnd = true
            show(session, trip, key: "arrived", symbol: sf("flag.checkered"),
                 text: "Arrived at \(target.name)", stepDist: 0, total: 0, time: 0)
            drawGuide()
            return
          }
        } else if toRoadEnd < 40 || onRoute {
          pastRoadEnd = true
        }
      }
      if !pastRoadEnd, !route.maneuvers.isEmpty {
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
        var text = step.instruction.isEmpty ? step.road : step.instruction
        var key = "step-\(stepIndex)"
        if rerouteInFlightIsReroute && routeInFlight {
          text = "Recalculating…"
          key = "recalculating"
        } else if rerouteFailed {
          text = "Couldn't recalculate, retrying"
          key = "reroute-failed"
        }
        show(session, trip, key: key, symbol: sf(symbolName(step.symbol)),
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
    var text = "Head \(CarGeo.compass(b)) · \(formattedDist) to \(target.name)"
    if route == nil, let status = CarBridge.shared.straightLineStatus,
      status.targetId == target.id
    {
      text += " · \(status.reason)"
    }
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
      m.instructionVariants = CarGuidanceView.instructionVariants(text)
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
import UIKit

/// Draws the phone app's waypoint pins for the CarPlay map: the coloured
/// teardrop with the type's glyph, as lib/screens/map/waypoint_pin_renderer.dart
/// draws it (48x62 pt, tip at the waypoint).
///
/// The glyphs are the app's own SVG artwork, rasterised ahead of time by
/// Flutter's SVG renderer and bundled as Flutter assets under
/// assets/icons/car_waypoint_glyphs/<typeId>.png (black, alpha = coverage).
enum CarWaypointPin {
  static let logicalWidth: CGFloat = 48
  static let logicalHeight: CGFloat = 62
  /// Same as the phone map's waypoint icon size.
  static let mapIconSize = 0.9
  /// Rendered at 3x like the phone pins.
  static let pixelRatio: CGFloat = 3
  /// App default pin colour (WaypointColors.defaultColor, #EF6C00).
  static let defaultColor = UIColor(red: 0xEF / 255, green: 0x6C / 255, blue: 0x00 / 255, alpha: 1)

  private static let headRadius: CGFloat = 20
  private static let headCenter = CGPoint(x: 24, y: 24)
  private static let glyphBox: CGFloat = 23
  private static let dark = UIColor(red: 0x1C / 255, green: 0x1C / 255, blue: 0x1E / 255, alpha: 1)

  private static var glyphs: [String: UIImage] = [:]
  private static var pins: [String: UIImage] = [:]

  /// Flutter asset bundle directory inside the app.
  private static var flutterAssets: URL? {
    Bundle.main.privateFrameworksURL?
      .appendingPathComponent("App.framework/flutter_assets")
  }

  static func glyph(typeId: String) -> UIImage? {
    if let g = glyphs[typeId] { return g }
    guard let base = flutterAssets else { return nil }
    let url = base.appendingPathComponent("assets/icons/car_waypoint_glyphs/\(typeId).png")
    guard let img = UIImage(contentsOfFile: url.path) else { return nil }
    glyphs[typeId] = img
    return img
  }

  static func parseColor(_ hex: String) -> UIColor? {
    var h = hex.trimmingCharacters(in: .whitespaces).replacingOccurrences(of: "#", with: "")
    if h.count == 8 { h = String(h.suffix(6)) }
    guard h.count == 6, let v = UInt64(h, radix: 16) else { return nil }
    return UIColor(
      red: CGFloat((v >> 16) & 0xFF) / 255, green: CGFloat((v >> 8) & 0xFF) / 255,
      blue: CGFloat(v & 0xFF) / 255, alpha: 1)
  }

  /// Relative luminance, as Flutter's Color.computeLuminance.
  private static func isLight(_ c: UIColor) -> Bool {
    var r: CGFloat = 0, g: CGFloat = 0, b: CGFloat = 0, a: CGFloat = 0
    c.getRed(&r, green: &g, blue: &b, alpha: &a)
    func f(_ u: CGFloat) -> CGFloat {
      u <= 0.04045 ? u / 12.92 : pow((u + 0.055) / 1.055, 2.4)
    }
    return 0.2126 * f(r) + 0.7152 * f(g) + 0.0722 * f(b) > 0.5
  }

  /// Teardrop outline: a circle head tapering to a tip at the bottom edge.
  static func teardrop() -> UIBezierPath {
    let cx = headCenter.x, cy = headCenter.y, r = headRadius
    let tipY = logicalHeight - 1
    let d = tipY - cy
    let theta = acos(r / d)
    let tx = r * sin(theta), ty = r * cos(theta)
    let a1 = atan2(ty, tx)
    let sweep = -(2 * CGFloat.pi - (CGFloat.pi - 2 * a1))
    let p = UIBezierPath()
    p.move(to: CGPoint(x: cx, y: tipY))
    p.addLine(to: CGPoint(x: cx + tx, y: cy + ty))
    // Sample the arc from a1 through a1 + sweep (clockwise in UIKit's y-down space).
    let steps = 180
    for i in 1...steps {
      let a = a1 + sweep * CGFloat(i) / CGFloat(steps)
      p.addLine(to: CGPoint(x: cx + r * cos(a), y: cy + r * sin(a)))
    }
    p.close()
    return p
  }

  /// Pin image name and image for [typeId] in [colorHex]. Falls back to the
  /// Location type when the glyph is missing.
  static func pin(typeId: String, colorHex: String?) -> (image: UIImage, name: String) {
    let color = colorHex.flatMap(parseColor) ?? defaultColor
    var type = typeId
    var glyphImage = glyph(typeId: type)
    if glyphImage == nil {
      type = "location"
      glyphImage = glyph(typeId: type)
    }
    var r: CGFloat = 0, g: CGFloat = 0, b: CGFloat = 0, a: CGFloat = 0
    color.getRed(&r, green: &g, blue: &b, alpha: &a)
    let key = String(format: "atlix-pin-%@-%02X%02X%02X", type, Int(r * 255), Int(g * 255), Int(b * 255))
    if let cached = pins[key] { return (cached, key) }
    let img = draw(glyph: glyphImage, color: color)
    pins[key] = img
    return (img, key)
  }

  private static func draw(glyph: UIImage?, color: UIColor) -> UIImage {
    let format = UIGraphicsImageRendererFormat()
    format.scale = pixelRatio
    format.opaque = false
    let size = CGSize(width: logicalWidth, height: logicalHeight)
    let image = UIGraphicsImageRenderer(size: size, format: format).image { rc in
      let c = rc.cgContext
      let pin = teardrop()
      let light = isLight(color)
      let outline = light ? dark : UIColor.white

      // Soft shadow, then body, then a thin ring for contrast on imagery.
      c.saveGState()
      c.setShadow(
        offset: CGSize(width: 0, height: 1.5 * pixelRatio), blur: 2.5 * pixelRatio,
        color: UIColor.black.withAlphaComponent(0.35).cgColor)
      color.setFill()
      pin.fill()
      c.restoreGState()

      outline.setStroke()
      pin.lineWidth = 2
      pin.lineJoinStyle = .round
      pin.stroke()

      guard let glyph, let cg = glyph.cgImage else { return }
      let gw = glyph.size.width * glyph.scale
      let gh = glyph.size.height * glyph.scale
      let s = glyphBox / max(gw, gh)
      let w = gw * s, h = gh * s
      let rect = CGRect(x: headCenter.x - w / 2, y: headCenter.y - h / 2, width: w, height: h)
      c.saveGState()
      c.beginTransparencyLayer(auxiliaryInfo: nil)
      c.translateBy(x: rect.minX, y: rect.maxY)
      c.scaleBy(x: 1, y: -1)
      c.draw(cg, in: CGRect(x: 0, y: 0, width: w, height: h))
      c.setBlendMode(.sourceIn)
      c.setFillColor((light ? dark : UIColor.white).cgColor)
      c.fill(CGRect(x: 0, y: 0, width: w, height: h))
      c.endTransparencyLayer()
      c.restoreGState()
    }
    return image
  }
}

/// Decision for popping CarPlay back to the root map template.
/// `CPInterfaceController.templates` includes the root template, so a count
/// of 0 or 1 means the map is already on top and there is nothing to pop.
/// Calling popToRootTemplate then fails with "No templates were available to
/// be popped", which CarPlay throws as an exception when no completion
/// handler is passed. The old code always called it.
enum CarPlayTemplateStack {
  static func shouldPopToRoot(templateCount: Int) -> Bool {
    templateCount > 1
  }
}

/// Text and travel estimates for the CarPlay trip preview ("Go") card.
enum CarPlayPreviewCard {
  /// Summary line before the route is known: the plain distance, never
  /// called a straight line.
  static func summaryVariants(distance: String) -> [String] {
    [distance]
  }

  /// Note under the summary, longest first.
  static let noteVariants = ["Road, then off-road", "Road + off-road"]

  /// Why there is no road route. Uses short forms for small screens.
  static func straightLineNotes(reason: String) -> [String] {
    var short = reason
    if let r = short.range(of: " — ") { short = String(short[..<r.lowerBound]) }
    return [short, short]
  }

  static func duration(_ seconds: Double) -> String {
    let m = max(1, Int((seconds / 60).rounded()))
    if m < 60 { return "\(m) min" }
    return m % 60 == 0 ? "\(m / 60) hr" : "\(m / 60) hr \(m % 60) min"
  }

  /// Address line under the destination name. The waypoint type, unless it
  /// is empty or repeats the name.
  static func address(type: String, name: String) -> String {
    let t = type.trimmingCharacters(in: .whitespacesAndNewlines)
    if t.isEmpty || t.caseInsensitiveCompare(name.trimmingCharacters(in: .whitespacesAndNewlines)) == .orderedSame {
      return "Waypoint"
    }
    return t
  }

  /// Back to Truck / Camp. An unnamed saved target is titled just "Truck"
  /// or "Camp", so its grey line must say something else.
  static func campAddress(kind: String, name: String) -> String {
    let label = kind == "camp" ? "Camp" : "Truck"
    if label.caseInsensitiveCompare(name.trimmingCharacters(in: .whitespacesAndNewlines)) == .orderedSame {
      return "Saved location"
    }
    return label
  }

  struct Estimates {
    let distance: Measurement<UnitLength>
    /// Seconds; negative means unknown, which CarPlay shows as "--".
    let time: TimeInterval
  }

  /// Road route distance (plus its off-road leg) and time when a route is
  /// known; otherwise the straight-line distance and an unknown time.
  /// Distance is negative (shown as "--") when there is no GPS fix yet.
  static func estimates(
    straightLineMeters: Double?, routeMeters: Double?, routeSeconds: Double?,
    offRoadMeters: Double?, metric: Bool
  ) -> Estimates {
    var meters: Double?
    var time: TimeInterval = -1
    if let routeMeters, routeMeters.isFinite, routeMeters >= 0 {
      let off = max(0, offRoadMeters ?? 0)
      meters = routeMeters + off
      if let routeSeconds, routeSeconds.isFinite, routeSeconds >= 0 {
        // 1.4 m/s walking pace on the off-road leg, as in guidance.
        time = routeSeconds + off / 1.4
      }
    } else if let straightLineMeters, straightLineMeters.isFinite, straightLineMeters >= 0 {
      meters = straightLineMeters
    }
    guard let m = meters else {
      return Estimates(distance: Measurement(value: -1, unit: .meters), time: -1)
    }
    return Estimates(distance: displayDistance(m, metric: metric), time: time)
  }

  /// Same units as the guidance estimates.
  static func displayDistance(_ meters: Double, metric: Bool) -> Measurement<UnitLength> {
    let clamped = max(0, meters)
    if metric {
      return clamped >= 1000
        ? Measurement(value: clamped / 1000, unit: .kilometers)
        : Measurement(value: clamped, unit: .meters)
    }
    let miles = clamped / 1609.344
    return miles >= 0.2
      ? Measurement(value: miles, unit: .miles)
      : Measurement(value: clamped * 3.28084, unit: .feet)
  }
}
