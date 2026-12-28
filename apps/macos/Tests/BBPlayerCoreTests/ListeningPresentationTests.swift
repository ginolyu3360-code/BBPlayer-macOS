import Foundation
import XCTest
@testable import BBPlayerCore

final class ListeningPresentationTests: XCTestCase {
    func testLegacyLyricSettingsKeepTheirOriginalValuesAndGetNewDefaults() throws {
        let legacy = Data(#"{"fontSize":27,"spacing":18,"translationRatio":0.7,"accent":false,"edgeMask":true}"#.utf8)
        let presentation = try JSONDecoder().decode(LyricPresentation.self, from: legacy).normalized
        XCTAssertEqual(presentation.fontSize, 27)
        XCTAssertEqual(presentation.spacing, 18)
        XCTAssertEqual(presentation.translationRatio, 0.7)
        XCTAssertFalse(presentation.accent)
        XCTAssertEqual(presentation.alignment, .leading)
        XCTAssertEqual(presentation.typeface, .standard)
    }

    func testLyricOpacityStepsDownWithDistanceAndMaintainsIncreasedContrast() {
        XCTAssertEqual(LyricPresentation.rowOpacity(distance: 0, increasedContrast: false), 1)
        let nearby = LyricPresentation.rowOpacity(distance: 1, increasedContrast: false)
        let distant = LyricPresentation.rowOpacity(distance: 6, increasedContrast: false)
        XCTAssertGreaterThan(nearby, distant)
        XCTAssertGreaterThan(LyricPresentation.rowOpacity(distance: 6, increasedContrast: true), distant)
    }

    func testWordHighlightRespectsTimestampsAndKeepsCompletedWordsHighlighted() {
        let word = LyricWord(text: "test", start: 8, end: 8.5)
        XCTAssertEqual(word.highlightFraction(at: 7.99), 0)
        XCTAssertEqual(word.highlightFraction(at: 8.25), 0.5)
        XCTAssertEqual(word.highlightFraction(at: 8.5), 1)
        XCTAssertEqual(word.highlightFraction(at: 10), 1)
        XCTAssertEqual(word.highlightFraction(at: .nan), 0)
        XCTAssertEqual(LyricWord(text: "test", start: 8, end: 8).highlightFraction(at: 8), 1)
    }

    func testWaveformMeasuresBoundedPeaksFromActualSamples() {
        let signal: [Float] = [0, -0.25, 0.5, -0.1, 0.6, -1.2, .nan, 0]
        signal.withUnsafeBufferPointer { samples in
            XCTAssertEqual(NativePlaybackEngine.waveformPeaks(samples, bins: 4), [0.25, 0.5, 1, 0])
            XCTAssertEqual(NativePlaybackEngine.waveformPeaks(samples, bins: 0), [])
            XCTAssertEqual(NativePlaybackEngine.waveformPeaks(samples, bins: 9), [])
        }
    }
}
