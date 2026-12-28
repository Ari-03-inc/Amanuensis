import Foundation

// Runs the real AppModel against the stand-ins in AppModelFakes.swift. `Scripts/check-app-model.sh`
// points it at a scratch data folder and the real model catalog. Each check starts a fresh AppModel.

@main
struct AppModelChecks {
    @MainActor static func main() async {
        var passed = 0
        var failed = false
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(
            "amanuensis-app-model-\(UUID())")
        defer { try? FileManager.default.removeItem(at: root) }
        for (index, (name, check)) in checks.enumerated() {
            dataDirectory = root.appendingPathComponent("\(index)")
            setenv(AppDataDirectory.environmentKey, dataDirectory.path, 1)
            do {
                try await check()
                passed += 1
                print("PASS: \(name)")
            } catch {
                print("FAIL: \(name): \(error)")
                failed = true
            }
        }
        if failed { exit(1) }
        print("\(passed) app model checks passed.")
    }

    @MainActor static let checks: [(String, @MainActor () async throws -> Void)] = [
        ("A recording is transcribed, pasted and saved", dictationCompletes),
        ("A fresh install starts on the default model and keeps a later choice", freshInstallDefault),
        ("The recommended download replaces a model without the language", recommendedDownloadReplaces),
        ("Apple Speech leaves modes that record, or soon will, alone", appleSpeechLeavesWorkingModes),
        ("Sleep while Stop is still closing the file keeps the audio", stopThenSleepKeepsAudio),
        ("Sleep during a History retry keeps the retry's audio", sleepDuringRetryKeepsAudio),
        ("Cancel during a History retry removes the retry's audio", cancelDuringRetryRemovesAudio),
        (
            "Releasing push-to-talk does not end a recording another control started",
            pushToTalkReleaseIsScoped
        ),
    ]

    /// Where the current check's AppModel keeps its data.
    @MainActor static var dataDirectory = URL(fileURLWithPath: "/")

    @MainActor static func dictationCompletes() async throws {
        let model = makeModel()
        model.toggleRecording()
        try await until { model.phase == .recording }
        model.toggleRecording()
        try await until { model.phase == .complete }
        let entry = try require(model.history.first, "History has the recording")
        try expect(entry.finalText == "Hello from the fake speech engine", "final text: \(entry.finalText)")
        try expect(TextDelivery.current?.delivered == [entry.finalText], "The text was pasted once")
        try expect(audioExists(entry, in: model), "The audio is kept")
    }

    @MainActor static func freshInstallDefault() async throws {
        let model = AppModel()
        let expected = DictationMode.freshSpeechModelID(
            for: model.settings.language, models: model.library.models)
        try expect(model.modes.allSatisfy { $0.speechModelID == expected }, "Modes start on \(expected)")
        // Apple Speech cannot detect the language, so a mode that needs that keeps its model.
        model.settings.dictationLanguage = .english
        model.settings.automaticModeSelection = false
        model.settings.selectedModeID = model.modes[0].id
        for index in model.modes.indices {
            model.modes[index].speechModelID = DictationMode.defaultSpeechModelID
        }
        model.modes[1].language = .automatic
        // Not offered before macOS says what it supports, or while the model downloads.
        let locales = model.appleSpeech.locales
        model.appleSpeech.locales = nil
        try expect(!model.canUseAppleSpeechInstead, "Unknown Apple Speech languages are not offered")
        model.appleSpeech.locales = locales
        model.library.progress[DictationMode.defaultSpeechModelID] = 0.5
        try expect(!model.canUseAppleSpeechInstead, "Apple Speech is not offered during the download")
        model.library.progress = [:]
        model.useAppleSpeechInstead()
        let reopened = AppModel()
        for (index, mode) in reopened.modes.enumerated() {
            let kept = index == 1 ? DictationMode.defaultSpeechModelID : "apple-speech"
            try expect(mode.speechModelID == kept, "\(mode.name) uses \(kept) after a restart")
        }
    }

    @MainActor static func recommendedDownloadReplaces() async throws {
        let model = makeModel()
        for index in model.modes.indices {
            model.modes[index].speechModelID = DictationMode.defaultSpeechModelID
        }
        model.modes[1].language = .english
        model.settings.dictationLanguage = .code("sv")
        try expect(!model.canUseAppleSpeechInstead, "Apple Speech lacks Swedish here")
        let models = model.library.models
        ModelCatalog.recommended[.code("sv")] = models.first { $0.id == "parakeet-v3" }
        ModelCatalog.recommended[.english] = models.first { $0.id == DictationMode.defaultSpeechModelID }
        defer { ModelCatalog.recommended = [:] }
        // Parakeet has English too, but English modes wait for the model recommended for English.
        model.modes[3].language = .english
        model.modes[3].speechModelID = "apple-speech"
        // A model the user picks during the download stays.
        model.library.duringInstall = { [weak model] in
            model?.modes[2].speechModelID = "cohere-transcribe-2-nano"
        }
        await model.downloadAndUseRecommendedSpeech()
        for (index, mode) in model.modes.enumerated() {
            let kept = [
                1: DictationMode.defaultSpeechModelID, 2: "cohere-transcribe-2-nano", 3: "apple-speech",
            ]
            let speech = kept[index] ?? "parakeet-v3"
            try expect(mode.speechModelID == speech, "\(mode.name) uses \(speech)")
        }
    }

    @MainActor static func appleSpeechLeavesWorkingModes() async throws {
        let shared = DictationMode.defaultSpeechModelID
        defer { ModelCatalog.recommended = [:] }
        for downloading in [false, true] {
            let model = makeModel()
            // A plain download of Swedish's recommendation never takes over the mode, so it does not count.
            ModelCatalog.recommended[.code("sv")] = model.library.models.first { $0.id == "parakeet-v3" }
            model.library.progress["parakeet-v3"] = 0.5
            if downloading {
                model.library.progress[shared] = 0.5
            } else {
                model.library.installedModelIDs = [shared]
            }
            for index in model.modes.indices { model.modes[index].speechModelID = shared }
            model.appleSpeech.locales?["sv"] = Locale(identifier: "sv_SE")
            model.modes[1].language = .code("sv")
            model.settings.selectedModeID = model.modes[1].id
            try expect(model.canUseAppleSpeechInstead, "Apple Speech has Swedish and the model does not")
            model.useAppleSpeechInstead()
            for (index, mode) in model.modes.enumerated() {
                let speech = index == 1 ? "apple-speech" : shared
                try expect(mode.speechModelID == speech, "\(mode.name) uses \(speech)")
            }
        }
    }

    @MainActor static func stopThenSleepKeepsAudio() async throws {
        let model = makeModel()
        model.audio.holdsStop = true
        model.toggleRecording()
        try await until { model.phase == .recording }
        // Stop, then sleep before the capture has handed over its file.
        model.toggleRecording()
        try await until { model.audio.isStopping }
        let preserving = Task { await model.preserveUnfinishedRecording() }
        try await until { model.statusMessage == "Saving unfinished work…" }
        try await settle()
        model.audio.finishStop()
        try await finish(preserving)
        let entry = try require(model.history.first, "History has the recording")
        try expect(entry.status == .interrupted, "status: \(entry.status)")
        try expect(audioExists(entry, in: model), "The only audio survives, so Retry can use it")
    }

    @MainActor static func sleepDuringRetryKeepsAudio() async throws {
        let model = makeModel()
        model.toggleRecording()
        try await until { model.phase == .recording }
        model.toggleRecording()
        try await until { model.phase == .complete }
        let original = try require(model.history.first, "History has the recording")
        model.appleSpeech.holdsTranscription = true
        let retrying = Task { await model.retryRecording(original) }
        try await until { model.appleSpeech.isTranscribing }
        // Preservation cancels the held transcription, which ends the retry.
        try await finish(Task { await model.preserveUnfinishedRecording() })
        try await finish(retrying)
        let attempt = try require(model.history.first { $0.id != original.id }, "History has the retry")
        try expect(attempt.status == .interrupted, "status: \(attempt.status)")
        try expect(audioExists(attempt, in: model), "The retry keeps its own audio")
        try expect(audioExists(original, in: model), "The original keeps its audio")
    }

    @MainActor static func cancelDuringRetryRemovesAudio() async throws {
        let model = makeModel()
        model.toggleRecording()
        try await until { model.phase == .recording }
        model.toggleRecording()
        try await until { model.phase == .complete }
        let original = try require(model.history.first, "History has the recording")
        model.appleSpeech.holdsTranscription = true
        let retrying = Task { await model.retryRecording(original) }
        try await until { model.appleSpeech.isTranscribing }
        let attempt = try require(model.history.first { $0.id != original.id }, "History has the retry")
        // Cancel asks for a second press to confirm.
        model.requestCancelRecording()
        model.requestCancelRecording()
        try await finish(retrying)
        try await until { model.phase == .idle }
        try expect(!model.history.contains { $0.id == attempt.id }, "The retry's row is gone")
        try expect(!audioExists(attempt, in: model), "No audio is left without a row")
        try expect(audioExists(original, in: model), "The original keeps its audio")
    }

    @MainActor static func pushToTalkReleaseIsScoped() async throws {
        let model = makeModel()
        // A recording started from the button or menu.
        model.toggleRecording()
        try await until { model.phase == .recording }
        shortcuts().onPushToTalk(false)
        try await settle()
        try expect(model.phase == .recording, "phase after a stray release: \(model.phase)")
        model.toggleRecording()
        try await until { model.phase == .complete }
        // A recording the toggle shortcut started survives a push-to-talk press and release.
        shortcuts().onToggle()
        try await until { model.phase == .recording }
        shortcuts().onPushToTalk(true)
        shortcuts().onPushToTalk(false)
        try await settle()
        try expect(model.phase == .recording, "phase after push-to-talk: \(model.phase)")
        // A recording push-to-talk started still ends on release.
        model.toggleRecording()
        try await until { model.phase == .complete }
        shortcuts().onPushToTalk(true)
        try await until { model.phase == .recording }
        shortcuts().onPushToTalk(false)
        try await until { model.phase == .complete }
    }

    // MARK: Helpers

    /// A fresh AppModel that dictates in English with Apple Speech, which the speech stand-in transcribes,
    /// whatever the Mac's language.
    @MainActor static func makeModel() -> AppModel {
        let model = AppModel()
        model.settings.dictationLanguage = .english
        for index in model.modes.indices { model.modes[index].speechModelID = "apple-speech" }
        return model
    }

    /// Waits for a task, failing instead of hanging if it does not end.
    @MainActor static func finish(_ task: Task<Void, Never>) async throws {
        var done = false
        Task {
            await task.value
            done = true
        }
        try await until { done }
    }

    @MainActor static func audioExists(_ entry: RecordingEntry, in model: AppModel) -> Bool {
        guard let name = entry.audioFileName else { return false }
        let url = dataDirectory.appendingPathComponent("Recordings").appendingPathComponent(name)
        return FileManager.default.fileExists(atPath: url.path)
    }

    @MainActor static func shortcuts() -> GlobalShortcuts { GlobalShortcuts.current! }

    /// Lets queued main-actor work run.
    @MainActor static func settle() async throws {
        for _ in 0..<50 { await Task.yield() }
        try await Task.sleep(for: .milliseconds(50))
    }

    @MainActor static func until(_ condition: () -> Bool, timeout: Duration = .seconds(5)) async throws {
        let deadline = ContinuousClock.now + timeout
        while !condition() {
            guard ContinuousClock.now < deadline else { throw Failure("Timed out waiting") }
            try await Task.sleep(for: .milliseconds(10))
        }
    }

    static func expect(_ condition: Bool, _ message: String) throws {
        if !condition { throw Failure(message) }
    }

    static func require<T>(_ value: T?, _ message: String) throws -> T {
        guard let value else { throw Failure(message) }
        return value
    }

    struct Failure: Error, CustomStringConvertible {
        let description: String
        init(_ description: String) { self.description = description }
    }
}
