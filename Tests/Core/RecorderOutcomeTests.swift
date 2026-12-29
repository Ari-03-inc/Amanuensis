import Foundation
import Testing

@testable import AmanuensisCore

struct RecorderOutcomeTests {
    /// Delivered text says its cleanup was skipped, offers the mode editor, and floats even in Hidden.
    @Test func skippedCleanupIsNeverSilent() {
        let inserted = RecorderOutcome(.inserted(app: "Mail"), recordingID: nil, withoutCleanup: true, at: 0)
        #expect(inserted.label == "Inserted in Mail (no cleanup)")
        #expect(inserted.kind == .warning && inserted.action == .openModes && inserted.deadline == 2)
        // Pasting still comes first: without it the text is only on the clipboard.
        let copied = RecorderOutcome(.needsAccessibility, recordingID: nil, withoutCleanup: true, at: 0)
        #expect(copied.label == "Copied. Press ⌘V (no cleanup)" && copied.action == .allowPaste)
        for style in RecorderStyle.allCases {
            #expect(
                RecorderLayout.presentedStyle(
                    saved: style, alwaysShow: false, busy: false, cancellationPending: false,
                    outcome: inserted) == .mini)
        }
        // With nothing delivered, there was nothing to clean up.
        let silent = RecorderOutcome(.noSpeech, recordingID: nil, withoutCleanup: true, at: 0)
        #expect(silent.label == "No speech detected" && !silent.withoutCleanup)
    }

    @Test func failuresNeverExpire() {
        var outcome = RecorderOutcome(.cleanupFailed, recordingID: UUID(), at: 100)
        outcome.pointerLeft(at: 200)
        #expect(outcome.deadline == nil)
        #expect(!outcome.isExpired(at: 10_000))
    }

    @Test func presentedStyleFloatsFailuresAndHidesQuietOutcomesInHidden() {
        let success = RecorderOutcome(.inserted(app: nil), recordingID: nil, at: 0)
        let failure = RecorderOutcome(.failed(nil), recordingID: nil, at: 0)
        let warning = RecorderOutcome(.needsAccessibility, recordingID: nil, at: 0)
        func style(
            _ saved: RecorderStyle, alwaysShow: Bool = false, busy: Bool = false, outcome: RecorderOutcome?
        )
            -> RecorderStyle?
        {
            RecorderLayout.presentedStyle(
                saved: saved, alwaysShow: alwaysShow, busy: busy, cancellationPending: false, outcome: outcome
            )
        }
        #expect(style(.mini, outcome: nil) == nil)
        #expect(style(.mini, alwaysShow: true, outcome: nil) == .mini)
        #expect(style(.mini, outcome: success) == .mini)
        #expect(style(.notch, outcome: success) == .notch)
        #expect(style(.notch, outcome: failure) == .mini)
        #expect(style(.hidden, alwaysShow: true, busy: true, outcome: nil) == nil)
        #expect(style(.hidden, outcome: success) == nil)
        #expect(style(.hidden, outcome: failure) == .mini)
        // The Accessibility hint behaves like other self-closing outcomes.
        #expect(style(.mini, outcome: warning) == .mini)
        #expect(style(.notch, outcome: warning) == .notch)
        #expect(style(.hidden, outcome: warning) == nil)
        #expect(
            RecorderLayout.presentedStyle(
                saved: .hidden, alwaysShow: false, busy: true, cancellationPending: true, outcome: nil)
                == .mini)
    }

    @Test func dataDirectoryOverrideReplacesApplicationSupport() throws {
        let override = try AppDataDirectory.url(environment: [
            AppDataDirectory.environmentKey: "/tmp/proof/data"
        ])
        #expect(override.path == "/tmp/proof/data")
        #expect(throws: AppDataDirectory.OverrideError.self) {
            try AppDataDirectory.url(environment: [AppDataDirectory.environmentKey: "relative/data"])
        }
        let standard = try AppDataDirectory.url(environment: [:])
        #expect(standard.lastPathComponent == "Amanuensis")
        #expect(standard.deletingLastPathComponent().lastPathComponent == "Application Support")
    }
}
