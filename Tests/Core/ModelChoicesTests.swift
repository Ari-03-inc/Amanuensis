import Foundation
import Testing

@testable import AmanuensisCore

struct TranscriptionSpeedTests {
    private let start = Date(timeIntervalSinceReferenceDate: 800_000_000)

    private func entry(
        _ id: String, seconds: Double, audio: Double, at offset: TimeInterval
    ) -> RecordingEntry {
        var entry = RecordingEntry(mode: DictationMode.make(preset: .dictation))
        entry.status = .complete
        entry.createdAt = start.addingTimeInterval(offset)
        entry.duration = audio
        entry.transcriptionSeconds = seconds
        entry.speechSnapshot = ModelDescriptor(
            id: id, name: id, provider: "", purpose: .speech, location: .local, family: .whisper, summary: "")
        return entry
    }

    @Test func speedIsTotalTimeOverTotalAudioOfTheNewestRecordings() throws {
        // A 5 s clip took 1 s and a 55 s clip took 2 s: 3 s for 60 s of audio, so 1.5 s per 30 s.
        // A typical clip's rate would say 3.5 s, overstating what the short clip's padding cost.
        let history = [
            entry("whisper-tiny", seconds: 1, audio: 5, at: 0),
            entry("whisper-tiny", seconds: 2, audio: 55, at: 1),
        ]
        let samples = try #require(TranscriptionSpeed.samples(in: history)["whisper-tiny"])
        let speed = try #require(TranscriptionSpeed.secondsPer30(samples, installedAt: nil, apiModelID: nil))
        #expect(abs(speed - 1.5) < 0.000_1)
        // Only the newest ten count: twelve old slow ones followed by ten fast ones.
        let many =
            (0..<12).map { entry("m", seconds: 10, audio: 10, at: Double($0)) }
            + (12..<22).map { entry("m", seconds: 1, audio: 10, at: Double($0)) }
        let newest = try #require(
            TranscriptionSpeed.secondsPer30(
                TranscriptionSpeed.samples(in: many)["m"] ?? [], installedAt: nil, apiModelID: nil))
        #expect(abs(newest - 3) < 0.000_1)
    }
}

/// The Models screen's filters and orders, over the bundled catalog.
struct ModelListOptionsTests {
    private let models: [ModelDescriptor]
    private let readiness = RecordingReadiness(
        requireLocalProcessing: true, installedModelIDs: ["whisper-tiny", "parakeet-v2", "s1-mini"],
        connectedProviders: [], appleSpeechReadyLanguages: ["en"], appleSpeechLanguages: ["en", "fr"],
        cleanupHelperAvailable: true)

    init() throws {
        models = try ModelDescriptor.catalog(from: Data(contentsOf: ModelCatalogTests.catalogURL))
    }

    private func ids(_ options: ModelListOptions) -> [String] {
        options.apply(to: models, readiness: readiness, speeds: [:]).map(\.id)
    }

    @Test func aLanguageKeepsOnlySpeechModelsThatTranscribeIt() {
        let french = ids(ModelListOptions(language: "fr"))
        #expect(french.contains("apple-speech"))  // macOS lists French on this Mac
        #expect(french.contains("whisper-tiny") && french.contains("parakeet-v3"))
        #expect(french.contains("openai-transcribe"))  // the provider decides
        #expect(!french.contains("whisper-tiny.en") && !french.contains("parakeet-v2"))
        #expect(!french.contains("moonshine-tiny"))
        let welsh = ids(ModelListOptions(language: "cy"))
        #expect(!welsh.contains("apple-speech") && welsh.contains("whisper-tiny"))
        // Cleanup ignores the language.
        #expect(ids(ModelListOptions(purpose: .cleanup, language: "fr")).contains("s1-mini"))
    }
}

/// How the Models screen divides the bundled catalog into families.
struct ModelGroupTests {
    private let models: [ModelDescriptor]

    init() throws {
        models = try ModelDescriptor.catalog(from: Data(contentsOf: ModelCatalogTests.catalogURL))
    }

    private func groups(_ belongs: (ModelDescriptor) -> Bool) -> [ModelGroup] {
        ModelGroup.groups(of: models.filter(belongs), in: models)
    }

    @Test func aFoldedGroupKeepsItsFirstModelAndTheOnesInUse() throws {
        let speech = groups { $0.purpose == .speech }
        let whisper = try #require(speech.first { $0.name == "Whisper" })
        #expect(whisper.folded(keeping: []).map(\.id) == ["whisper-large-v3-turbo-8bit"])
        #expect(
            whisper.folded(keeping: ["whisper-tiny", "parakeet-v2"]).map(\.id)
                == ["whisper-large-v3-turbo-8bit", "whisper-tiny"])
        // Each API is another provider, so none is folded away.
        let api = try #require(speech.last)
        #expect(api.folded(keeping: []) == api.models && api.models.count == 3)
    }
}

/// Pickers and the Models screen file models with `availability`; recording uses `blocker`. Both must
/// agree, or a picker would offer a "ready" model that recording then refuses.
struct ModelAvailabilityTests {
    private let models: [ModelDescriptor]

    init() throws {
        models = try ModelDescriptor.catalog(from: Data(contentsOf: ModelCatalogTests.catalogURL))
            .map { $0.applying(["compatible-transcribe": "whisper-1"]) }
    }

    @Test func readyAndAbleToTranscribeIsExactlyNoBlocker() {
        let states = [
            RecordingReadiness(
                requireLocalProcessing: true, installedModelIDs: [], connectedProviders: [],
                appleSpeechReadyLanguages: [], appleSpeechLanguages: ["en", "fr"],
                cleanupHelperAvailable: true),
            RecordingReadiness(
                requireLocalProcessing: false,
                installedModelIDs: ["whisper-tiny.en", "s1-mini", "qwen3-asr-0.6b"],
                connectedProviders: [.openAI, .openAICompatible], appleSpeechReadyLanguages: ["fr"],
                appleSpeechLanguages: ["en", "fr"], cleanupHelperAvailable: false),
            RecordingReadiness(
                requireLocalProcessing: true, installedModelIDs: ["parakeet-v3"], connectedProviders: [.groq],
                appleSpeechReadyLanguages: ["en"], appleSpeechLanguages: nil, cleanupHelperAvailable: true),
        ]
        for readiness in states {
            for language in [SpeechLanguage.english, .code("fr"), .code("ja"), .automatic] {
                for model in models {
                    let fits = model.purpose == .cleanup || readiness.canTranscribe(language, with: model)
                    let ready = readiness.availability(of: model, language: language) == .ready
                    #expect(
                        (ready && fits) == (readiness.blocker(for: model, language: language) == nil),
                        "\(model.id) in \(language.name)")
                }
            }
        }
    }
}
