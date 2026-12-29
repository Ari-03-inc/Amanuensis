import Foundation
import Testing

@testable import AmanuensisCore

struct RecordingReadinessTests {
    private let apple = ModelDescriptor(
        id: "apple-speech", name: "Apple Speech", provider: "Apple", purpose: .speech, location: .system,
        family: .apple, summary: "")
    private let parakeet = ModelDescriptor(
        id: "parakeet-v2", name: "Parakeet TDT 0.6B V2", provider: "NVIDIA", purpose: .speech,
        location: .local, family: .parakeet, summary: "")
    private let s1mini = ModelDescriptor(
        id: "s1-mini", name: "S1-mini", provider: "Superwhisper", purpose: .cleanup, location: .local,
        family: .s1mini, summary: "")
    private let openAICleanup = ModelDescriptor(
        id: "openai-cleanup", name: "OpenAI Cleanup", provider: "OpenAI", purpose: .cleanup,
        location: .cloud, family: .openAI, summary: "", apiModelID: "gpt-4.1-mini")
    /// As the catalog has it: no model ID until the user picks one.
    private let compatibleSpeech = ModelDescriptor(
        id: "compatible-transcribe", name: "OpenAI-compatible Transcription", provider: "OpenAI-compatible",
        purpose: .speech, location: .cloud, family: .openAICompatible, summary: "", languages: [],
        detectsLanguage: true)

    /// A fresh install: nothing downloaded, no keys, Apple Speech assets missing, local-only on.
    private let fresh = RecordingReadiness(
        requireLocalProcessing: true, installedModelIDs: [], connectedProviders: [],
        appleSpeechReadyLanguages: [], appleSpeechLanguages: ["en", "fr"], cleanupHelperAvailable: true)

    @Test func appleSpeechModesNeedItsAssetsAndRecordWithoutS1Mini() {
        #expect(
            fresh.blocker(
                speech: apple, cleanup: nil, cleanupModelID: nil, language: .english, identifySpeakers: false)
                == .appleSpeechNotReady(language: "en"))
        var prepared = fresh
        prepared.appleSpeechReadyLanguages = ["en"]
        #expect(
            prepared.blocker(
                speech: apple, cleanup: nil, cleanupModelID: nil, language: .english, identifySpeakers: false)
                == nil)
        // Missing cleanup alone never blocks, installed or not, and is never silent.
        for installed in [[], ["s1-mini"]] as [Set<String>] {
            prepared.installedModelIDs = installed
            #expect(
                prepared.blocker(
                    speech: apple, cleanup: s1mini, cleanupModelID: s1mini.id, language: .english,
                    identifySpeakers: false)
                    == nil)
            #expect((prepared.cleanupGap(for: s1mini) == nil) == !installed.isEmpty)
        }
        let gap = fresh.cleanupGap(for: s1mini)
        #expect(gap?.marker == "Cleanup needs S1-mini")
        #expect(gap?.notice == "Cleanup was skipped because S1-mini is not installed.")
    }

    @Test func onlyCleanupThatIsNotSetUpIsSkipped() {
        var readiness = fresh
        // An API the policy refuses stays blocked, not skipped, so the policy is never worked around.
        #expect(readiness.cleanupGap(for: openAICleanup) == nil)
        readiness.requireLocalProcessing = false
        #expect(readiness.cleanupGap(for: openAICleanup) == .keyMissing(provider: "OpenAI"))
        readiness.connectedProviders = [.openAI]
        #expect(readiness.cleanupGap(for: openAICleanup) == nil)
        // A broken build is not something setting up a model fixes.
        readiness.installedModelIDs = ["s1-mini"]
        readiness.cleanupHelperAvailable = false
        #expect(readiness.cleanupGap(for: s1mini) == nil)
    }

    @Test func localOnlyBlocksAPIModelsBeforeTheirKeyIsChecked() {
        var readiness = fresh
        readiness.installedModelIDs = ["parakeet-v2"]
        #expect(
            readiness.blocker(
                speech: parakeet, cleanup: openAICleanup, cleanupModelID: openAICleanup.id,
                language: .english, identifySpeakers: false)
                == .blockedByLocalOnly(modelName: "OpenAI Cleanup"))
        readiness.requireLocalProcessing = false
        #expect(
            readiness.blocker(
                speech: parakeet, cleanup: openAICleanup, cleanupModelID: openAICleanup.id,
                language: .english, identifySpeakers: false) == nil)
        #expect(readiness.cleanupGap(for: openAICleanup) == .keyMissing(provider: "OpenAI"))
        readiness.connectedProviders = [.openAI]
        #expect(
            readiness.blocker(
                speech: parakeet, cleanup: openAICleanup, cleanupModelID: openAICleanup.id,
                language: .english, identifySpeakers: false) == nil)
    }

    @Test func unsupportedEnginesAndSettingsBlockEvenWhenInstalled() {
        var readiness = fresh
        readiness.installedModelIDs = ["parakeet-v2", "s1-mini", "ollama-cleanup"]
        // A mode saved with the retired Ollama row names a cleanup model the catalog no longer has.
        let retired = readiness.blocker(
            speech: parakeet, cleanup: nil, cleanupModelID: "ollama-cleanup", language: .english,
            identifySpeakers: false)
        #expect(retired == .cleanupModelMissing)
        #expect(retired?.shortReason == "No cleanup model")
        #expect(
            readiness.blocker(
                speech: parakeet, cleanup: nil, cleanupModelID: nil, language: .english,
                identifySpeakers: true)
                == .speakerIdentificationUnavailable)
        readiness.cleanupHelperAvailable = false
        #expect(
            readiness.blocker(
                speech: parakeet, cleanup: s1mini, cleanupModelID: s1mini.id, language: .english,
                identifySpeakers: false)
                == .cleanupHelperMissing)
        #expect(
            readiness.blocker(
                speech: parakeet, cleanup: nil, cleanupModelID: nil, language: .english,
                identifySpeakers: false)
                == nil)
    }

    @Test func languagesTheSpeechModelCannotHandleBlockBeforeInstallation() {
        var cohere = parakeet
        cohere.name = "Cohere Transcribe"
        cohere.languages = ["en", "fr"]
        cohere.detectsLanguage = false
        let french = SpeechLanguage.code("fr")
        // Installing would not help, so the language is reported first.
        #expect(
            fresh.blocker(
                speech: cohere, cleanup: nil, cleanupModelID: nil, language: .code("sw"),
                identifySpeakers: false)
                == .unsupportedLanguage(modelName: "Cohere Transcribe", language: .code("sw")))
        #expect(
            fresh.blocker(
                speech: cohere, cleanup: nil, cleanupModelID: nil, language: french, identifySpeakers: false)
                == .modelNotInstalled("Cohere Transcribe"))
        #expect(
            fresh.blocker(
                speech: cohere, cleanup: nil, cleanupModelID: nil, language: .automatic,
                identifySpeakers: false)
                == .unsupportedLanguage(modelName: "Cohere Transcribe", language: .automatic))
        var detecting = cohere
        detecting.detectsLanguage = true
        #expect(fresh.canTranscribe(.automatic, with: detecting))
    }

    @Test func appleSpeechLanguagesComeFromMacOSAndAssetsArePerLanguage() {
        var readiness = fresh
        readiness.appleSpeechReadyLanguages = ["en"]
        #expect(
            readiness.blocker(
                speech: apple, cleanup: nil, cleanupModelID: nil, language: .english, identifySpeakers: false)
                == nil
        )
        #expect(
            readiness.blocker(
                speech: apple, cleanup: nil, cleanupModelID: nil, language: .code("fr"),
                identifySpeakers: false)
                == .appleSpeechNotReady(language: "fr"))
        #expect(
            readiness.blocker(
                speech: apple, cleanup: nil, cleanupModelID: nil, language: .code("sw"),
                identifySpeakers: false)
                == .unsupportedLanguage(modelName: "Apple Speech", language: .code("sw")))
        #expect(
            readiness.blocker(
                speech: apple, cleanup: nil, cleanupModelID: nil, language: .automatic,
                identifySpeakers: false)
                == .unsupportedLanguage(modelName: "Apple Speech", language: .automatic))
        // Before macOS answers at launch, no language is held against Apple Speech, only its assets.
        readiness.appleSpeechLanguages = nil
        #expect(
            readiness.blocker(
                speech: apple, cleanup: nil, cleanupModelID: nil, language: .code("sw"),
                identifySpeakers: false)
                == .appleSpeechNotReady(language: "sw"))
    }

    @Test func cleanupLanguagesOnlyWarnAndProvidersDecideForAPIModels() {
        var english = s1mini
        english.languages = ["en"]
        var readiness = fresh
        readiness.installedModelIDs = ["parakeet-v2", "s1-mini"]
        var multilingual = parakeet
        multilingual.languages = ["en", "fr"]
        #expect(!english.declares(.code("fr")))
        #expect(
            readiness.blocker(
                speech: multilingual, cleanup: english, cleanupModelID: english.id, language: .code("fr"),
                identifySpeakers: false)
                == nil)
        var api = openAICleanup
        api.purpose = .speech
        api.languages = []
        api.detectsLanguage = true
        #expect(readiness.canTranscribe(.code("sw"), with: api))
        #expect(readiness.canTranscribe(.automatic, with: api))
    }

    /// The server may be on this Mac, but nothing proves inference stays there, so it is an API.
    @Test func compatibleServersAreAPIsThatNeedAnAddressAndAModel() {
        var readiness = fresh
        readiness.connectedProviders = [.openAICompatible]
        var configured = compatibleSpeech
        configured.apiModelID = "whisper-1"
        #expect(
            readiness.blocker(
                speech: configured, cleanup: nil, cleanupModelID: nil, language: .english,
                identifySpeakers: false) == .blockedByLocalOnly(modelName: "OpenAI-compatible Transcription"))
        readiness.requireLocalProcessing = false
        #expect(
            readiness.blocker(
                speech: configured, cleanup: nil, cleanupModelID: nil, language: .automatic,
                identifySpeakers: false) == nil)
        // An address without a model ID for this purpose is not set up, and neither is no address.
        #expect(
            readiness.blocker(
                speech: compatibleSpeech, cleanup: nil, cleanupModelID: nil, language: .english,
                identifySpeakers: false) == .providerNotSetUp(provider: "OpenAI-compatible"))
        readiness.connectedProviders = []
        let missing = readiness.blocker(
            speech: configured, cleanup: nil, cleanupModelID: nil, language: .english, identifySpeakers: false
        )
        #expect(missing == .providerNotSetUp(provider: "OpenAI-compatible"))
        #expect(missing?.shortReason == "Needs server setup")
    }
}

struct SetupChecklistTests {
    @Test func onlyTranscribedRecordingsImplySetup() {
        func entry(_ status: RecordingStatus) -> RecordingEntry {
            var entry = RecordingEntry(mode: DictationMode.make(preset: .dictation))
            entry.status = status
            return entry
        }
        #expect(!SetupChecklist.isImplied(by: UsageStatistics(), history: []))
        // A first try before setup was finished fails validation or the microphone prompt.
        #expect(
            !SetupChecklist.isImplied(by: UsageStatistics(), history: [entry(.failed), entry(.interrupted)]))
        #expect(SetupChecklist.isImplied(by: UsageStatistics(), history: [entry(.failed), entry(.complete)]))
        #expect(SetupChecklist.isImplied(by: UsageStatistics(), history: [entry(.noSpeech)]))
        // History may have been deleted while usage totals remain.
        #expect(SetupChecklist.isImplied(by: UsageStatistics(sessions: 1), history: []))
    }
}
