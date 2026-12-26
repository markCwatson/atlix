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

}
