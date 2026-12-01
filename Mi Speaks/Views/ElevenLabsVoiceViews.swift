//
//  ElevenLabsVoiceViews.swift
//  Mi Speaks
//
//  The ElevenLabs part of the voice chooser, and what the reader says about it.
//

import AVFoundation
import ElevenLabsVoice
import SwiftUI

/// The chooser page's state. The facts live in `ElevenLabsAccount`.
@MainActor
final class ElevenLabsSettings: ObservableObject {

    @Published private(set) var voices: [ElevenLabsVoice] = []
    @Published private(set) var isLoading = false
    @Published private(set) var hasKey = false
    @Published private(set) var hasConsent = false
    @Published private(set) var model: ElevenLabsModel = .flash
    @Published private(set) var previewing: String?
    @Published private(set) var savedBytes: Int64 = 0
    @Published var problem: String?

    private let account: ElevenLabsAccount
    private let cache: ElevenLabsAudioCache
    private let makeClient: @Sendable (String) -> ElevenLabsClient
    private var player: AVAudioPlayer?
    private var previewTask: Task<Void, Never>?

    init(account: ElevenLabsAccount = .shared,
         cache: ElevenLabsAudioCache = .shared,
         makeClient: @escaping @Sendable (String) -> ElevenLabsClient = { ElevenLabsClient(apiKey: $0) }) {
        self.account = account
        self.cache = cache
        self.makeClient = makeClient
    }

    func refresh() {
        hasKey = account.hasKey
        hasConsent = account.hasConsent
        model = account.model
        savedBytes = cache.totalBytes
    }

    func saveKey(_ key: String) -> Bool {
        guard account.saveKey(key) else {
            problem = String(localized: "The API key could not be saved to the Keychain.")
            return false
        }
        problem = nil
        voices = []
        refresh()
        return true
    }

    func removeKey() {
        stopPreview()
        account.removeKey()
        voices = []
        problem = nil
        refresh()
    }

    func setConsent(_ allowed: Bool) {
        if !allowed { stopPreview() }
        account.hasConsent = allowed
        refresh()
    }

    func setModel(_ chosen: ElevenLabsModel) {
        account.model = chosen
        refresh()
    }

    /// Sends only the key, to list what the account can speak in.
    func loadVoices() async {
        guard !isLoading, let key = account.apiKey else { return }
        isLoading = true
        defer { isLoading = false }
        do {
            let loaded = try await makeClient(key).voices()
            guard account.apiKey == key else { return }
            voices = loaded.sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
            problem = nil
        } catch {
            show(error)
        }
    }

    func choose(_ voice: ElevenLabsVoice) -> String {
        account.rememberName(voice.name, for: voice.id)
        return CloudVoiceID.tag(for: voice.id)
    }

    /// A short sample. It uses a few credits, and the page says so.
    func preview(_ voice: ElevenLabsVoice, text: String) {
        let wasPlaying = previewing == voice.id
        stopPreview()
        guard !wasPlaying, account.isAllowed, let key = account.apiKey else { return }
        previewing = voice.id
        let request = ElevenLabsSpeechRequest(text: text, voiceID: voice.id, model: account.model)
        let client = makeClient(key)
        previewTask = Task { [weak self] in
            do {
                let audio = try await client.speech(request)
                guard let self, !Task.isCancelled else { return }
                try AVAudioSession.sharedInstance().setCategory(.playback, mode: .spokenAudio)
                let player = try AVAudioPlayer(data: audio)
                self.player = player
                player.play()
                try await Task.sleep(for: .seconds(player.duration))
                self.previewing = nil
            } catch {
                guard let self, !Task.isCancelled, !(error is CancellationError) else { return }
                self.previewing = nil
                self.show(error)
            }
        }
    }

    func stopPreview() {
        previewTask?.cancel()
        previewTask = nil
        player?.stop()
        player = nil
        previewing = nil
    }

    func deleteSavedAudio() {
        cache.removeAll()
        refresh()
    }

    private func show(_ error: Error) {
        problem = (error as? ElevenLabsError).map(ElevenLabsSpeechEngine.message(for:))
            ?? error.localizedDescription
    }
}

/// One row in the voice chooser that leads to everything ElevenLabs.
struct ElevenLabsVoiceSections: View {
    @Binding var selectedVoice: String
    let onChosen: () -> Void

    var body: some View {
        Section {
            NavigationLink {
                ElevenLabsVoicePage(selectedVoice: $selectedVoice, onChosen: onChosen)
            } label: {
                HStack {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("ElevenLabs Voices")
                        Text(ElevenLabsAccount.shared.name(forTag: selectedVoice)
                             ?? String(localized: "Use your own API key"))
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                    Spacer()
                    if CloudVoiceID.isCloud(selectedVoice) {
                        Image(systemName: "checkmark").foregroundStyle(Color.accentColor)
                    }
                }
            }
            .accessibilityIdentifier("voicePicker.elevenLabs")
        }
    }
}

struct ElevenLabsVoicePage: View {
    @Binding var selectedVoice: String
    let onChosen: () -> Void

    @EnvironmentObject private var entitlementManager: EntitlementManager
    @StateObject private var settings = ElevenLabsSettings()
    @State private var typedKey = ""
    @State private var askingPermission = false

    private var isUnlocked: Bool {
        entitlementManager.hasPremium || !ElevenLabsAccount.requiresPremium
    }

    var body: some View {
        List {
            Section {
                if !isUnlocked {
                    Text("ElevenLabs voices are part of Premium.")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                } else if settings.hasKey {
                    accountRows
                } else {
                    keyRows
                }
                if let problem = settings.problem {
                    Label(problem, systemImage: "exclamationmark.triangle.fill")
                        .font(.footnote)
                        .foregroundStyle(.orange)
                }
            } footer: {
                Text("Optional. These voices use your own ElevenLabs account and need a connection. Every other voice in Mi Speaks reads on this device.")
            }

            if isUnlocked, settings.hasKey, settings.hasConsent {
                voiceRows
            }

            // Reachable without Premium or a key: it is the listener's storage.
            if settings.savedBytes > 0 || settings.hasKey {
                storageRows
            }
        }
        .navigationTitle("ElevenLabs Voices")
        .navigationBarTitleDisplayMode(.inline)
        .alert("Send text to ElevenLabs?", isPresented: $askingPermission) {
            Button("Cancel", role: .cancel) {}
            Button("Allow") { settings.setConsent(true) }
        } message: {
            Text("While an ElevenLabs voice is reading, the text being read, plus a little just ahead of it, is sent to ElevenLabs with your API key and uses your ElevenLabs credits. ElevenLabs' terms and privacy policy apply. Other voices keep your text on this device.")
        }
        .onAppear { settings.refresh() }
        .onDisappear { settings.stopPreview() }
        .task(id: settings.hasKey) {
            if isUnlocked, settings.hasKey, settings.voices.isEmpty { await settings.loadVoices() }
        }
    }

    @ViewBuilder private var keyRows: some View {
        SecureField("ElevenLabs API key", text: $typedKey)
            .textInputAutocapitalization(.never)
            .autocorrectionDisabled()
            .onSubmit(save)
        Button("Save API Key", action: save)
            .disabled(typedKey.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
        Text("Create a key that can use Text to Speech and read Voices, and give it a credit limit.")
            .font(.footnote)
            .foregroundStyle(.secondary)
        Link("Get an API key", destination: URL(string: "https://elevenlabs.io/app/settings/api-keys")!)
    }

    @ViewBuilder private var accountRows: some View {
        Toggle("Use ElevenLabs voices", isOn: Binding(
            get: { settings.hasConsent },
            set: { wanted in
                if wanted {
                    askingPermission = true
                } else {
                    settings.setConsent(false)
                    leaveCloudVoice()
                }
            }
        ))
        Picker("Model", selection: Binding(get: { settings.model }, set: { settings.setModel($0) })) {
            ForEach(ElevenLabsModel.allCases) { model in
                Text(verbatim: model.displayName).tag(model)
            }
        }
        Button("Remove API Key", role: .destructive) {
            typedKey = ""
            settings.removeKey()
            leaveCloudVoice()
        }
    }

    @ViewBuilder private var voiceRows: some View {
        Section {
            if settings.isLoading {
                ProgressView()
            } else if settings.voices.isEmpty {
                Button("Reload Voices") { Task { await settings.loadVoices() } }
            }
            ForEach(settings.voices) { voice in
                HStack {
                    Button {
                        selectedVoice = settings.choose(voice)
                        onChosen()
                    } label: {
                        HStack {
                            VStack(alignment: .leading, spacing: 2) {
                                Text(voice.name).foregroundStyle(Color.primary)
                                if let category = voice.category {
                                    Text(verbatim: category.capitalized)
                                        .font(.caption)
                                        .foregroundStyle(Color.secondary)
                                }
                            }
                            Spacer()
                            if selectedVoice == CloudVoiceID.tag(for: voice.id) {
                                Image(systemName: "checkmark").foregroundStyle(Color.accentColor)
                            }
                        }
                    }
                    .buttonStyle(.borderless)
                    Button {
                        settings.preview(voice, text: String(localized: "This is how I sound when I read to you."))
                    } label: {
                        Image(systemName: settings.previewing == voice.id
                              ? "stop.circle.fill" : "speaker.wave.2.circle.fill")
                            .font(.title2)
                    }
                    .buttonStyle(.borderless)
                    .accessibilityLabel("Preview \(voice.name)")
                }
            }
        } footer: {
            Text("Playing a sample also uses your ElevenLabs credits.")
        }
    }

    private var storageRows: some View {
        Section {
            LabeledContent("Saved audio") {
                Text(settings.savedBytes, format: .byteCount(style: .file))
            }
            Button("Delete Saved Audio", role: .destructive) { settings.deleteSavedAudio() }
                .disabled(settings.savedBytes == 0)
        } footer: {
            Text("Passages you've heard are saved, so hearing them again uses no credits. The oldest are removed above 1 GB.")
        }
    }

    private func save() {
        if settings.saveKey(typedKey) { typedKey = "" }
    }

    /// A voice that can no longer speak must not stay selected.
    private func leaveCloudVoice() {
        guard CloudVoiceID.isCloud(selectedVoice) else { return }
        selectedVoice = UserDefaults.standard.string(forKey: SystemFallbackVoice.preferredKey) ?? ""
    }
}

/// Shown while an ElevenLabs voice is selected: what listening will cost.
struct CloudVoiceUsageRow: View {
    let tag: String
    let text: String
    let isSpeaking: Bool
    /// Each passage reached may have saved another.
    let sentenceIndex: Int

    @State private var unsaved: Int?

    var body: some View {
        // A stack, not a Group: before there is a count the row is empty, and
        // an empty Group never runs the task that would fill it.
        VStack(alignment: .leading, spacing: 0) {
            if let unsaved {
                if unsaved == 0 {
                    Label("All of this is saved. Hearing it again uses no ElevenLabs credits.",
                          systemImage: "checkmark.circle")
                } else {
                    Label("ElevenLabs reads as you listen, using your credits. Characters of this document not yet saved: \(unsaved.formatted())",
                          systemImage: "cloud")
                }
            }
        }
        .foregroundStyle(.secondary)
        .fixedSize(horizontal: false, vertical: true)
        .task(id: "\(tag)|\(text.utf16.count)|\(isSpeaking)|\(sentenceIndex)") {
            // The text changes on every keystroke in the editor.
            try? await Task.sleep(for: .milliseconds(500))
            guard !Task.isCancelled, let voiceID = CloudVoiceID.voiceID(from: tag), !text.isEmpty else {
                if text.isEmpty { unsaved = nil }
                return
            }
            let document = text
            let model = ElevenLabsAccount.shared.model
            let count = await Task.detached(priority: .utility) {
                ElevenLabsAudioCache.shared.unsavedCharacters(
                    sentences: SentenceParser.parse(document).map(\.text), voiceID: voiceID, model: model
                )
            }.value
            if !Task.isCancelled { unsaved = count }
        }
    }
}

struct CloudVoiceProblemRow: View {
    let message: String
    let dismiss: () -> Void

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(.orange)
            Text(message)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 4)
            Button(action: dismiss) { Image(systemName: "xmark") }
                .buttonStyle(.plain)
                .foregroundStyle(.secondary)
                .accessibilityLabel("Dismiss")
        }
    }
}
