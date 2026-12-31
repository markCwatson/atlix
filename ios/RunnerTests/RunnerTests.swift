import CarPlay
import MapKit
import CoreLocation
import Flutter
@testable import Runner
import UIKit
import XCTest

class RunnerTests: XCTestCase {

  /// Old phone-directions path: always called popToRootTemplate, even when the
  /// map (root) template was already on top (template count 1).
  private func oldCodeWouldPopToRoot(templateCount: Int) -> Bool { true }

  func testPhoneDirectionsWithMapAlreadyOnTopDoesNotPopToRoot() {
    // CarPlay showing only the root map template.
    XCTAssertTrue(oldCodeWouldPopToRoot(templateCount: 1), "old code popped with nothing to pop")
    XCTAssertFalse(CarPlayTemplateStack.shouldPopToRoot(templateCount: 1))
    XCTAssertFalse(CarPlayTemplateStack.shouldPopToRoot(templateCount: 0))
  }

  func testPhoneDirectionsWithPushedTemplateStillPopsToRoot() {
    // e.g. the Waypoints list is pushed above the map: pop back so the route shows.
    XCTAssertTrue(CarPlayTemplateStack.shouldPopToRoot(templateCount: 2))
    XCTAssertTrue(CarPlayTemplateStack.shouldPopToRoot(templateCount: 3))
  }

  func testRecordingReplyParsesExplicitSuccess() {
    let reply = CarRecordingReply.parse(["ok": true, "code": "started"])
    XCTAssertEqual(reply, .ok(code: "started"))
  }

  func testRecordingReplyParsesExplicitErrorReason() {
    let reply = CarRecordingReply.parse([
      "ok": false,
      "code": "pro_required",
      "message": "Atlix Pro is required to record tracks.",
    ])
    XCTAssertEqual(
      reply,
      .error(code: "pro_required", message: "Atlix Pro is required to record tracks."))
  }

  func testRecordingReplyTreatsMissingOrFailedReplyAsError() {
    // Old code did (r as? String), which turned nil / NSNull / FlutterError /
    // FlutterMethodNotImplemented into nil ("success").
    if case .ok = CarRecordingReply.parse(nil) {
      XCTFail("nil reply must be treated as an error")
    }
    if case .ok = CarRecordingReply.parse(NSNull()) {
      XCTFail("NSNull reply must be treated as an error")
    }
    if case .ok = CarRecordingReply.parse(FlutterMethodNotImplemented) {
      XCTFail("FlutterMethodNotImplemented must be treated as an error")
    }
    let flutterErr = FlutterError(code: "ERR", message: "Channel failed", details: nil)
    XCTAssertEqual(
      CarRecordingReply.parse(flutterErr),
      .error(code: "ERR", message: "Channel failed"))
  }

  func testSnapshotParsesAndUpdatesRecordingTrackPoints() {
    var snap = CarSnapshot(json: [
      "recording": [
        "status": "recording",
        "canStart": false,
        "points": [[44.65, -63.57], [44.66, -63.58]],
      ]
    ])
    XCTAssertEqual(snap.recordingStatus, "recording")
    XCTAssertEqual(snap.recordingTrack.count, 2)
    XCTAssertEqual(snap.recordingTrack[0].latitude, 44.65, accuracy: 0.0001)

    snap.applyRecording([
      "status": "stopped",
      "canStart": false,
      "points": [],
    ])
    XCTAssertEqual(snap.recordingStatus, "stopped")
    XCTAssertTrue(snap.recordingTrack.isEmpty)
  }


  // MARK: CarPlay / Android Auto guidance view

  private var eastRoute: [CLLocationCoordinate2D] {
    (0...10).map { CLLocationCoordinate2D(latitude: 44.65, longitude: -63.60 + Double($0) * 0.002) }
  }

  func testRemainingRouteHidesThePartAlreadyDriven() {
    let here = CLLocationCoordinate2D(latitude: 44.6501, longitude: -63.595)
    let ahead = CarGuidanceView.remainingRoute(from: here, line: eastRoute)
    XCTAssertGreaterThanOrEqual(ahead.count, 2)
    XCTAssertEqual(ahead[0].latitude, 44.65, accuracy: 1e-6)
    XCTAssertEqual(ahead[0].longitude, -63.595, accuracy: 1e-5)
    XCTAssertTrue(ahead.dropFirst().allSatisfy { $0.longitude > -63.595 })
    XCTAssertEqual(ahead.last!.longitude, eastRoute.last!.longitude, accuracy: 1e-9)
  }

  func testRemainingRouteKeepsWholeRouteWhenOffRoute() {
    let off = CLLocationCoordinate2D(latitude: 44.6520, longitude: -63.595)
    let ahead = CarGuidanceView.remainingRoute(from: off, line: eastRoute)
    XCTAssertEqual(ahead.count, eastRoute.count)
  }

  func testGuidancePaddingCentresVehicleBetweenCardAndRightEdge() {
    // Small 800x480 screen, card ends at x = 380.
    let p = CarGuidanceView.guidancePadding(
      width: 800, height: 480, safeTop: 0, safeLeft: 380, safeBottom: 0, safeRight: 0)
    let pt = CarGuidanceView.cameraPoint(width: 800, height: 480, padding: p)
    XCTAssertEqual(pt.x, 380 + (800 - 380) / 2, accuracy: 0.01)
    XCTAssertEqual(pt.y, 480 * 0.60, accuracy: 0.01)
  }

  func testGuidancePaddingUsesSafeAreaOnWideScreen() {
    let p = CarGuidanceView.guidancePadding(
      width: 1280, height: 720, safeTop: 60, safeLeft: 520, safeBottom: 0, safeRight: 80)
    let pt = CarGuidanceView.cameraPoint(width: 1280, height: 720, padding: p)
    XCTAssertEqual(pt.x, (520 + 1200) / 2, accuracy: 0.01)
    XCTAssertEqual(pt.y, 60 + (720 - 60) * 0.60, accuracy: 0.01)
  }

  func testGuidancePaddingEstimatesCardWhenSafeAreaDoesNotShowIt() {
    let p = CarGuidanceView.guidancePadding(
      width: 800, height: 480, safeTop: 0, safeLeft: 0, safeBottom: 0, safeRight: 0)
    let pt = CarGuidanceView.cameraPoint(width: 800, height: 480, padding: p)
    XCTAssertEqual(pt.x, (400 + 800) / 2, accuracy: 0.01)
  }

  func testGuidancePaddingKeepsVehicleOnScreenWithExtremeInsets() {
    let cases: [(Double, Double, Double, Double)] = [
      (0, 0, 0, 0), (0, 790, 0, 0), (0, 0, 0, 790), (470, 780, 470, 780), (0, 400, 0, 399),
    ]
    for (t, l, b, r) in cases {
      let p = CarGuidanceView.guidancePadding(
        width: 800, height: 480, safeTop: t, safeLeft: l, safeBottom: b, safeRight: r)
      let pt = CarGuidanceView.cameraPoint(width: 800, height: 480, padding: p)
      XCTAssertGreaterThan(pt.x, 0, "\(t) \(l) \(b) \(r)")
      XCTAssertLessThan(pt.x, 800)
      XCTAssertGreaterThan(pt.y, 0)
      XCTAssertLessThan(pt.y, 480)
    }
    // Very large left inset leaves too little open area: fall back to the middle.
    let p = CarGuidanceView.guidancePadding(
      width: 800, height: 480, safeTop: 0, safeLeft: 700, safeBottom: 0, safeRight: 0)
    XCTAssertEqual(CarGuidanceView.cameraPoint(width: 800, height: 480, padding: p).x, 400, accuracy: 0.01)
  }

  func testRemainingRouteNeverDropsTheDestinationBeforeTheEnd() {
    for i in 0..<10 {
      let here = CLLocationCoordinate2D(latitude: 44.65005, longitude: -63.60 + Double(i) * 0.002 + 0.0005)
      let ahead = CarGuidanceView.remainingRoute(from: here, line: eastRoute)
      XCTAssertGreaterThanOrEqual(ahead.count, 2)
      XCTAssertEqual(ahead.last!.longitude, eastRoute.last!.longitude, accuracy: 1e-9)
      XCTAssertGreaterThanOrEqual(ahead.first!.longitude, here.longitude - 1e-6)
    }
  }

  func testInstructionVariantsOfferShorterText() {
    XCTAssertEqual(
      CarGuidanceView.instructionVariants("Turn left onto Lucasville Road."),
      ["Turn left onto Lucasville Road.", "Turn left"])
    XCTAssertEqual(CarGuidanceView.instructionVariants("Recalculating…"), ["Recalculating…"])
  }


  // MARK: CarPlay Go card (trip preview)

  func testGoCardLoadingSummaryDoesNotSayStraightLine() {
    XCTAssertEqual(
      CarPlayPreviewCard.summaryVariants(distance: "91.0 km"),
      ["91.0 km"])
    XCTAssertEqual(
      CarPlayPreviewCard.straightLineNotes(reason: "No road within 5 km — showing direct bearing"),
      ["No road within 5 km", "No road within 5 km"])
    XCTAssertEqual(CarPlayPreviewCard.duration(1800), "30 min")
    XCTAssertEqual(CarPlayPreviewCard.duration(3900), "1 hr 5 min")
  }

  func testGoCardNoteIsShortAndHasNoPlaceholder() {
    XCTAssertEqual(CarPlayPreviewCard.noteVariants, ["Road, then off-road", "Road + off-road"])
    for v in CarPlayPreviewCard.noteVariants + CarPlayPreviewCard.summaryVariants(distance: "91.0 km") {
      XCTAssertFalse(v.trimmingCharacters(in: .whitespaces).isEmpty)
      XCTAssertNotEqual(v.trimmingCharacters(in: .whitespaces), ".")
    }
  }

  func testGoCardAddressIsTheWaypointTypeNeverTheName() {
    XCTAssertEqual(CarPlayPreviewCard.address(type: "Stand", name: "S2E4"), "Stand")
    XCTAssertEqual(CarPlayPreviewCard.address(type: "Blind", name: "North blind"), "Blind")
    // Empty type, or a type that just repeats the name: generic label.
    XCTAssertEqual(CarPlayPreviewCard.address(type: "", name: "S2E4"), "Waypoint")
    XCTAssertEqual(CarPlayPreviewCard.address(type: "  ", name: "S2E4"), "Waypoint")
    XCTAssertEqual(CarPlayPreviewCard.address(type: "s2e4", name: "S2E4"), "Waypoint")
  }

  func testGoCardEstimatesFallBackToStraightLineWithUnknownTime() {
    let e = CarPlayPreviewCard.estimates(
      straightLineMeters: 91_000, routeMeters: nil, routeSeconds: nil, offRoadMeters: nil,
      metric: true)
    XCTAssertEqual(e.distance.unit, .kilometers)
    XCTAssertEqual(e.distance.value, 91.0, accuracy: 0.001)
    XCTAssertLessThan(e.time, 0, "unknown time shows as -- rather than 0 min")
  }

  func testGoCardEstimatesUseRoadRouteWhenKnown() {
    let e = CarPlayPreviewCard.estimates(
      straightLineMeters: 91_000, routeMeters: 120_000, routeSeconds: 5_400,
      offRoadMeters: 100, metric: true)
    XCTAssertEqual(e.distance.value, 120.1, accuracy: 0.001)
    XCTAssertEqual(e.time, 5_400 + 100 / 1.4, accuracy: 0.001)
  }

  func testGoCardEstimatesWithoutFixAreUnknown() {
    let e = CarPlayPreviewCard.estimates(
      straightLineMeters: nil, routeMeters: nil, routeSeconds: nil, offRoadMeters: nil,
      metric: true)
    XCTAssertLessThan(e.distance.value, 0, "unknown distance shows as --")
    XCTAssertLessThan(e.time, 0)
  }

  func testGoCardEstimatesImperialUnits() {
    let e = CarPlayPreviewCard.estimates(
      straightLineMeters: 16_093.44, routeMeters: nil, routeSeconds: nil, offRoadMeters: nil,
      metric: false)
    XCTAssertEqual(e.distance.unit, .miles)
    XCTAssertEqual(e.distance.value, 10.0, accuracy: 0.001)
    let short = CarPlayPreviewCard.estimates(
      straightLineMeters: 100, routeMeters: nil, routeSeconds: nil, offRoadMeters: nil,
      metric: false)
    XCTAssertEqual(short.distance.unit, .feet)
  }
  func testGoCardTruckAndCampAddressNeverRepeatsTheName() {
    XCTAssertEqual(CarPlayPreviewCard.campAddress(kind: "truck", name: "Truck · Hike start"), "Truck")
    XCTAssertEqual(CarPlayPreviewCard.campAddress(kind: "camp", name: "Camp · Marked spot"), "Camp")
    XCTAssertEqual(CarPlayPreviewCard.campAddress(kind: "truck", name: "Truck"), "Saved location")
    XCTAssertEqual(CarPlayPreviewCard.campAddress(kind: "camp", name: " camp "), "Saved location")
  }

  func testGoCardAppleObjectsKeepDestinationAddressAndUnknownTime() {
    guard #available(iOS 26.0, *) else { return }
    let address = MKAddress(fullAddress: "Stand", shortAddress: "Stand")
    XCTAssertEqual(address?.fullAddress, "Stand")
    XCTAssertEqual(address?.shortAddress, "Stand")
    let e = CarPlayPreviewCard.estimates(
      straightLineMeters: 91_000, routeMeters: nil, routeSeconds: nil, offRoadMeters: nil,
      metric: true)
    let item = MKMapItem(location: CLLocation(latitude: 44.65, longitude: -63.57), address: address)
    item.name = "S2E4"
    XCTAssertEqual(item.name, "S2E4")
    XCTAssertEqual(item.address?.fullAddress, "Stand")
    let estimates = CPTravelEstimates(distanceRemaining: e.distance, timeRemaining: e.time)
    XCTAssertEqual(estimates.timeRemaining, -1)
    XCTAssertEqual(estimates.distanceRemaining.value, 91.0, accuracy: 0.001)
    if #available(iOS 26.4, *) {
      let origin = CPNavigationWaypoint(
        centerPoint: CPLocationCoordinate3D(latitude: 44.65, longitude: -63.57, altitude: 0),
        locationThreshold: nil, nameVariants: ["Current Location"], addressVariants: [],
        entryPoints: [], timeZone: nil)
      let destination = CPNavigationWaypoint(
        centerPoint: CPLocationCoordinate3D(latitude: 44.7, longitude: -63.6, altitude: 0),
        locationThreshold: nil, nameVariants: ["S2E4"], addressVariants: ["Stand"],
        entryPoints: [], timeZone: nil)
      let choice = CPRouteChoice(
        summaryVariants: ["91.0 km straight line"], additionalInformationVariants: ["Road + off-road"],
        selectionSummaryVariants: ["91.0 km"])
      let trip = CPTrip(originWaypoint: origin, destinationWaypoint: destination, routeChoices: [choice])
      XCTAssertEqual(trip.destinationWaypoint.centerPoint.latitude, 44.7, accuracy: 0.0001)
      if #available(iOS 27.0, *) {
        XCTAssertEqual(trip.destinationWaypoint.nameVariants, ["S2E4"])
        XCTAssertEqual(trip.destinationWaypoint.addressVariants, ["Stand"])
      }
    }
  }
}
