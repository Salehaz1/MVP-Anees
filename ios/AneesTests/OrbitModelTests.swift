import XCTest
import CoreGraphics
@testable import Anees

/// The home screen's orbit is geometry with right answers: where a bubble is,
/// which one is on top, where the ring settles when the child lets go.
///
/// Mirrors the المدار sections of `scripts/logic-probe/main.swift`, which run
/// without Xcode. Keep the two in step.
final class OrbitModelTests: XCTestCase {

    private let ring = OrbitGeometry(count: 6)
    private let metrics = OrbitMetrics(side: 360)

    // MARK: - Geometry

    func testFirstBubbleStartsAtTwelveOClock() {
        let top = OrbitGeometry.unitOffset(at: ring.angle(of: 0, rotation: 0))
        XCTAssertEqual(top.width, 0, accuracy: 0.0001)
        XCTAssertEqual(top.height, -1, accuracy: 0.0001)
    }

    func testAnglesRunClockwiseOnScreen() {
        let quarter = OrbitGeometry.unitOffset(at: 90)
        XCTAssertEqual(quarter.width, 1, accuracy: 0.0001)
        XCTAssertEqual(quarter.height, 0, accuracy: 0.0001)
    }

    func testFocusedIndexFollowsTheRotation() {
        XCTAssertEqual(ring.focusedIndex(rotation: 0), 0)
        XCTAssertEqual(ring.focusedIndex(rotation: 60), 5)
        XCTAssertEqual(ring.focusedIndex(rotation: -60), 1)
        XCTAssertEqual(ring.focusedIndex(rotation: 29), 0)
        XCTAssertEqual(ring.focusedIndex(rotation: 31), 5)
        XCTAssertEqual(ring.focusedIndex(rotation: -1080), 0)
    }

    func testSnappingAlwaysLeavesABubbleOnTop() {
        for rotation in stride(from: -900.0, through: 900.0, by: 11.7) {
            let rest = ring.snapped(rotation)
            let top = ring.focusedIndex(rotation: rest)
            XCTAssertEqual(
                OrbitGeometry.normalized(ring.angle(of: top, rotation: rest)), 0,
                accuracy: 0.0001
            )
        }
    }

    /// A six-year-old's release is rarely clean. A flick carries the ring one
    /// bubble past the finger and no further.
    func testAFlickCarriesAtMostOneStep() {
        XCTAssertEqual(ring.settled(from: 10, projected: 900), 60)
        XCTAssertEqual(ring.settled(from: -10, projected: -900), -60)
        XCTAssertEqual(ring.settled(from: 10, projected: 14), 0)
    }

    func testTurningTakesTheShortWayRound() {
        XCTAssertEqual(ring.rotation(focusing: 1, from: 0), -60)
        XCTAssertEqual(ring.rotation(focusing: 5, from: 0), 60)
        for index in 0..<6 {
            XCTAssertLessThanOrEqual(abs(ring.rotation(focusing: index, from: 0)), 180)
            XCTAssertEqual(
                ring.focusedIndex(rotation: ring.rotation(focusing: index, from: 437)),
                index
            )
        }
    }

    /// `rotation` accumulates, so home is the nearest equivalent of zero —
    /// not zero itself, which would unwind every turn the child ever made.
    func testHomeDoesNotUnwind() {
        XCTAssertEqual(ring.home(from: 60), 0)
        XCTAssertEqual(ring.home(from: 1140), 1080)
        XCTAssertEqual(ring.focusedIndex(rotation: ring.home(from: -780)), 0)
    }

    func testFocusCrossFadesBetweenNeighbours() {
        XCTAssertEqual(ring.focus(at: 0), 1)
        XCTAssertEqual(ring.focus(at: 60), 0)
        XCTAssertEqual(ring.focus(at: 30), 0.5, accuracy: 0.0001)
        XCTAssertEqual(ring.focus(at: -30), 0.5, accuracy: 0.0001)
    }

    // MARK: - Metrics

    func testTheRingFitsEveryPhone() {
        for side: CGFloat in [280, 300, 345, 364, 386, 420] {
            let metrics = OrbitMetrics(side: side)
            let raised = metrics.bubbleDiameter
                * (1 + OrbitMetrics.focusBoost + OrbitMetrics.launchBoost)

            XCTAssertGreaterThan(metrics.radius, metrics.bubbleDiameter, "neighbours touch at \(side)")
            XCTAssertGreaterThan(
                metrics.radius, (raised + metrics.bubbleDiameter) / 2,
                "raised bubble hits its neighbour at \(side)"
            )
            XCTAssertGreaterThanOrEqual(metrics.bubbleDiameter, AppSpacing.minTouchTarget)
            XCTAssertGreaterThanOrEqual(metrics.owlWidth, AppSpacing.minTouchTarget)
            XCTAssertLessThanOrEqual(metrics.radius + metrics.bubbleDiameter / 2, side / 2)
        }
    }

    func testTheOwlIsOnAnElastic() {
        XCTAssertEqual(metrics.tethered(.zero), .zero)
        XCTAssertEqual(metrics.tethered(CGSize(width: 4, height: 0)).width, 4, accuracy: 0.2)
        XCTAssertLessThanOrEqual(
            metrics.tethered(CGSize(width: 5000, height: 0)).width, metrics.pullLimit
        )
    }

    // MARK: - Interaction

    func testStartsWithNothingChosenAndNothingRaised() {
        let orbit = OrbitInteraction(geometry: ring)
        XCTAssertEqual(orbit.phase, .resting)
        XCTAssertNil(orbit.selectedIndex)
        XCTAssertEqual(orbit.emphasis, 0)
        XCTAssertEqual(orbit.owlOffset, .zero)
        XCTAssertEqual(orbit.focusedIndex, 0)
    }

    func testATapOnTheOwlIsNotADrag() {
        var orbit = OrbitInteraction(geometry: ring)
        orbit.grab()
        orbit.drag(translation: CGSize(width: 3, height: -2), metrics: metrics)

        XCTAssertEqual(orbit.rotation, 0)
        XCTAssertEqual(orbit.release(metrics: metrics), .tap)
        XCTAssertNil(orbit.selectedIndex)
        XCTAssertEqual(orbit.owlOffset, .zero)
    }

    func testDraggingTurnsTheRingAndReleasingSelects() {
        var orbit = OrbitInteraction(geometry: ring)
        orbit.grab()
        orbit.drag(translation: CGSize(width: 70, height: 15), metrics: metrics)

        XCTAssertGreaterThan(orbit.rotation, 0)
        XCTAssertNil(orbit.selectedIndex, "nothing is chosen while the ring is moving")
        XCTAssertLessThan(
            hypot(orbit.owlOffset.width, orbit.owlOffset.height), metrics.pullLimit
        )

        let outcome = orbit.release(
            predicted: CGSize(width: 70, height: 15), metrics: metrics
        )

        XCTAssertEqual(outcome, .snapped(orbit.focusedIndex))
        XCTAssertEqual(orbit.selectedIndex, orbit.focusedIndex)
        XCTAssertEqual(orbit.rotation, ring.snapped(orbit.rotation), accuracy: 0.0001)
        XCTAssertEqual(orbit.owlOffset, .zero)
        XCTAssertEqual(orbit.phase, .resting)
    }

    /// `onEnded` is not called when the system takes a touch away. The owl
    /// must not be left in the air.
    func testAnInterruptedTouchStillLandsOnABubble() {
        var orbit = OrbitInteraction(geometry: ring)
        orbit.grab()
        orbit.drag(translation: CGSize(width: -55, height: 0), metrics: metrics)
        orbit.release(metrics: metrics)

        XCTAssertEqual(orbit.phase, .resting)
        XCTAssertEqual(orbit.owlOffset, .zero)
        XCTAssertEqual(orbit.selectedIndex, orbit.focusedIndex)
    }

    func testLaunchNeedsASelectionAndCannotBeInterrupted() {
        var unchosen = OrbitInteraction(geometry: ring)
        unchosen.launch(metrics: metrics)
        XCTAssertEqual(unchosen.phase, .resting)

        var orbit = OrbitInteraction(geometry: ring)
        orbit.focus(on: 4)
        orbit.launch(metrics: metrics)
        XCTAssertEqual(orbit.phase, .launching)

        let midFlight = orbit
        orbit.grab()
        orbit.drag(translation: CGSize(width: 80, height: 0), metrics: metrics)
        orbit.focus(on: 2)
        XCTAssertEqual(orbit, midFlight)
    }

    func testComingBackFromAnActivityRestoresTheStartingState() {
        var orbit = OrbitInteraction(geometry: ring)
        for _ in 0..<20 {
            orbit.grab()
            orbit.drag(translation: CGSize(width: 150, height: 0), metrics: metrics)
            orbit.release(metrics: metrics)
        }
        let spun = orbit.rotation
        XCTAssertGreaterThan(spun, 720)

        orbit.reset()

        XCTAssertEqual(orbit.phase, .resting)
        XCTAssertNil(orbit.selectedIndex)
        XCTAssertEqual(orbit.emphasis, 0)
        XCTAssertEqual(orbit.owlOffset, .zero)
        XCTAssertEqual(orbit.focusedIndex, 0)
        XCTAssertLessThanOrEqual(abs(orbit.rotation - spun), 180)
    }

    // MARK: - On the screen

    func testRingOrderIsClockwiseFromReading() {
        XCTAssertEqual(
            LearningModule.available,
            [.reading, .pronunciation, .writing, .handwriting, .game, .story]
        )
    }
}
