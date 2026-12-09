import AVFoundation
import Foundation
import Observation
import UIKit

/// Talk to Pi's recordings, in Application Support `voice/`: two AAC tracks per voice session, the microphone's
/// (`<session>.mic.m4a`) and Pi's voice as OpenAI sent it (`<session>.pi.m4a`), so neither voice is in them twice. Kept
/// on this iPhone only (not in backups). The conversation's spoken lines point into their role's track by offset
/// (`DisplayVoice`); a recording no conversation shows any more is deleted by `sweep`, as attachment images are.
/// (The first build kept one mixed `<session>.m4a`; its lines point into that, and it still plays.)
enum VoiceRecordings {
    enum Track: String {
        case mic, pi
    }

    /// Settings › Talk to Pi › Keep Recordings; on unless the user turned it off.
    static let keepKey = "voiceKeepRecordings"

    static var keep: Bool {
        get { UserDefaults.standard.object(forKey: keepKey) as? Bool ?? true }
        set { UserDefaults.standard.set(newValue, forKey: keepKey) }
    }

    static var directory: URL {
        var url = URL.applicationSupportDirectory.appending(path: "voice", directoryHint: .isDirectory)
        if !FileManager.default.fileExists(atPath: url.path) {
            try? FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
            var values = URLResourceValues()
            values.isExcludedFromBackup = true
            try? url.setResourceValues(values)
        }
        return url
    }

    static func url(_ session: String, _ track: Track) -> URL {
        directory.appending(path: "\(session).\(track.rawValue).m4a")
    }

    /// The file a line of `role` (`user`, `pi`) plays from, if there is one.
    static func file(_ session: String, role: String?) -> URL? {
        let track = url(session, role == "user" ? .mic : .pi)
        if FileManager.default.fileExists(atPath: track.path) { return track }
        let mixed = directory.appending(path: "\(session).m4a")
        return FileManager.default.fileExists(atPath: mixed.path) ? mixed : nil
    }

    private static func files() -> [URL] {
        ((try? FileManager.default.contentsOfDirectory(at: directory, includingPropertiesForKeys: [.fileSizeKey])) ?? [])
            .filter { $0.pathExtension == "m4a" }
    }

    /// The session a file belongs to: its name up to the first dot.
    private static func session(of file: URL) -> String {
        String(file.lastPathComponent.prefix { $0 != "." })
    }

    /// The sessions with a recording, and their total size in bytes.
    static func usage() -> (count: Int, bytes: Int64) {
        let files = files()
        let bytes = files.map { Int64((try? $0.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0) }.reduce(0, +)
        return (Set(files.map(session(of:))).count, bytes)
    }

    static func delete(_ session: String) {
        for file in files() where self.session(of: file) == session { try? FileManager.default.removeItem(at: file) }
    }

    /// Deletes the recordings of sessions not in `keeping`, except `live` (being recorded). Returns how many went.
    @discardableResult
    static func sweep(keeping: Set<String>, live: String?) -> Int {
        var removed: Set<String> = []
        for file in files() {
            let session = session(of: file)
            guard !keeping.contains(session), session != live else { continue }
            if (try? FileManager.default.removeItem(at: file)) != nil { removed.insert(session) }
        }
        return removed.count
    }

    /// Settings › Talk to Pi › Delete All Recordings. The transcripts stay.
    static func deleteAll(except live: String?) {
        sweep(keeping: [], live: live)
    }
}

/// Plays voice recordings in the transcript: one line (what the user said, what the voice said) from its bubble, or
/// from a session's header all its lines one after another, with a short pause between, as the conversation went
/// without the waits. One thing at a time; nothing of a session still being recorded. A back swipe stops it.
@MainActor
@Observable
final class VoicePlayback {
    static let shared = VoicePlayback()

    /// A line's place: the session, and the line's role and start (nil for the whole session).
    struct Key: Hashable {
        let session: String
        var line: String?

        init(session: String, line: DisplayVoice? = nil) {
            self.session = session
            self.line = line.map { "\($0.role ?? "")-\($0.startMs ?? -1)" }
        }
    }

    /// What is playing now.
    private(set) var playing: Key?

    private var players: [URL: AVAudioPlayer] = [:]
    private var task: Task<Void, Never>?

    func isPlaying(_ key: Key) -> Bool { playing == key }

    /// Whether a line can play: it has a place in a recording that exists and is complete.
    static func playable(_ line: DisplayVoice) -> Bool {
        line.startMs != nil && line.endMs != nil && RealtimeVoice.shared.recordingSession != line.session
            && VoiceRecordings.file(line.session, role: line.role) != nil
    }

    /// Plays `lines` in order (one, or a whole session's), or stops if `key` is what plays.
    func toggle(_ key: Key, lines: [DisplayVoice]) {
        if playing == key { return stop() }
        stop()
        let clips = lines.filter(Self.playable).compactMap { line -> (URL, TimeInterval, TimeInterval)? in
            guard let file = VoiceRecordings.file(line.session, role: line.role), let start = line.startMs, let end = line.endMs, end > start else { return nil }
            return (file, Double(start) / 1000, Double(end) / 1000)
        }
        guard !clips.isEmpty else { return }
        do {
            try AVAudioSession.sharedInstance().setCategory(.playback, mode: .spokenAudio)
            try AVAudioSession.sharedInstance().setActive(true)
        } catch {
            ChatStore.shared.diagnostics.record("warn", "voice", "Playing a recording failed: \(error.localizedDescription)")
            return
        }
        playing = key
        task = Task { [weak self] in
            for (index, (file, start, end)) in clips.enumerated() {
                guard let self, !Task.isCancelled else { return }
                if index > 0 { try? await Task.sleep(for: .milliseconds(350)) }
                guard !Task.isCancelled, let player = player(file) else { continue }
                // A little either side: transcription's speech marks can be tight.
                player.currentTime = max(0, start - 0.1)
                guard player.play() else { continue }
                let length = min(end + 0.2, player.duration) - player.currentTime
                try? await Task.sleep(for: .seconds(max(0.1, length)))
                player.pause()
            }
            guard !Task.isCancelled else { return }
            self?.stop()
        }
    }

    private func player(_ file: URL) -> AVAudioPlayer? {
        if let player = players[file] { return player }
        guard let player = try? AVAudioPlayer(contentsOf: file) else { return nil }
        player.prepareToPlay()
        players[file] = player
        return player
    }

    func stop() {
        task?.cancel()
        task = nil
        guard playing != nil || !players.isEmpty else { return }
        for player in players.values { player.stop() }
        players = [:]
        playing = nil
        // A voice session may be starting: only give the audio session back when nothing else holds it.
        if RealtimeVoice.shared.recordingSession == nil, RealtimeVoice.shared.liveSession == nil {
            try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)
        }
    }

    /// Stops playing: the recordings are being deleted.
    func forgetAll() {
        stop()
    }
}


/// Settings › Talk to Pi: the model and Pi's voice, whether sessions are recorded, and the recordings kept.
final class VoiceSettingsViewController: FormViewController {
    private var model = RealtimeVoice.model { didSet { RealtimeVoice.model = model; reload() } }
    private var voice = RealtimeVoice.voice { didSet { RealtimeVoice.voice = voice; reload() } }
    private var keep = VoiceRecordings.keep { didSet { VoiceRecordings.keep = keep; reload() } }
    private var usage = VoiceRecordings.usage() { didSet { reload() } }

    private var preview: VoicePreview { .shared }

    init() {
        super.init()
        title = "Talk to Pi"
        navigationItem.largeTitleDisplayMode = .never
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    override func viewDidDisappear(_ animated: Bool) {
        super.viewDidDisappear(animated)
        preview.stop()
    }

    override func sections() -> [FormSection] {
        var voiceFooter: [(String, UIColor)] = []
        if let error = preview.error { voiceFooter.append((error, .systemRed)) }
        voiceFooter.append(("The voice Pi speaks with, from OpenAI's Realtime API. A session already talking keeps its voice; the next one uses this. Samples use your OpenAI key once per voice.", .secondaryLabel))
        return [
            FormSection(id: "model", footer: .plain("\(RealtimeVoice.models.first { $0.id == model }?.detail ?? "") A session already talking keeps its model."), rows: [
                .picker("Model", options: RealtimeVoice.models.map { FormOption(id: $0.id, title: $0.name) }, selection: model) { [weak self] in self?.model = $0 }
                    .identifier("voice.model"),
            ]),
            FormSection(header: "Voice", footer: .attributed(Self.footer(voiceFooter)), rows: RealtimeVoice.voices.map { name in
                let selected = voice == name
                return .custom(id: name, make: { VoiceChoiceRowView() }, update: { [weak self] (row: VoiceChoiceRowView) in
                    row.set(name: name, selected: selected) { self?.voice = name }
                })
            }),
            FormSection(id: "keep", footer: "What you and Pi said is kept in the conversation either way. With this on, the audio is kept too, so you can play it back. Recordings stay on this iPhone, are not backed up, and go when their conversation is deleted.", rows: [
                .toggle("Keep Recordings", isOn: keep) { [weak self] in self?.keep = $0 }.identifier("voice.keep"),
            ]),
            FormSection(id: "recordings", rows: [
                .value("Recordings", usage.count == 0 ? "None" : "\(usage.count)"),
                .value("Space Used", usage.bytes.formatted(.byteCount(style: .file))),
                FormRow.button("Delete All Recordings", role: .destructive) { [weak self] in
                    self?.confirmDestructive("Delete all recordings?", message: "The transcripts stay in their conversations.", button: "Delete All Recordings") {
                        [weak self] in
                        VoicePlayback.shared.forgetAll()
                        VoiceRecordings.deleteAll(except: RealtimeVoice.shared.recordingSession)
                        self?.usage = VoiceRecordings.usage()
                    }
                }.enabled(usage.count > 0),
            ]),
        ]
    }

    /// Lines of a footer, 6 points apart, each in its color.
    private static func footer(_ lines: [(String, UIColor)]) -> NSAttributedString {
        let style = NSMutableParagraphStyle()
        style.paragraphSpacing = 6
        let text = NSMutableAttributedString()
        for (index, (line, color)) in lines.enumerated() {
            text.append(NSAttributedString(string: index == 0 ? line : "\n" + line, attributes: [
                .font: UIFont.preferredFont(forTextStyle: .footnote), .foregroundColor: color, .paragraphStyle: style,
            ]))
        }
        return text
    }
}

/// A voice in Settings › Talk to Pi: tap to choose it, or its button to hear a sample (`VoicePreview`).
private final class VoiceChoiceRowView: UIView {
    private var name = ""
    private var choose: (@MainActor () -> Void)?
    private let chooser = VoiceChooser()
    private let title = UILabel()
    private let checkmark = UIImageView(symbol: "checkmark", style: .body, weight: .semibold, color: .tintColor)
    private lazy var sample: UIButton = {
        var config = UIButton.Configuration.plain()
        config.preferredSymbolConfigurationForImage = .init(textStyle: .title2)
        config.contentInsets = .zero
        let button = UIButton(configuration: config, primaryAction: UIAction { [weak self] _ in
            guard let self else { return }
            VoicePreview.shared.toggle(name)
        })
        button.size(width: 30, height: 30)
        return button
    }()

    init() {
        super.init(frame: .zero)
        title.font = .preferredFont(forTextStyle: .body)
        title.adjustsFontForContentSizeCategory = true
        let content = UIStackView(.horizontal, spacing: 8, alignment: .center, [title, SpacerView(), checkmark])
        content.isUserInteractionEnabled = false
        chooser.addFilling(content)
        chooser.on(.touchUpInside) { [weak self] in self?.choose?() }
        chooser.isAccessibilityElement = true
        chooser.accessibilityTraits = .button
        addFilling(UIStackView(.horizontal, spacing: 12, alignment: .center, [chooser, sample]))
        heightAnchor.constraint(greaterThanOrEqualToConstant: 30).isActive = true
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    func set(name: String, selected: Bool, choose: @escaping @MainActor () -> Void) {
        self.name = name
        self.choose = choose
        title.text = name.capitalized
        checkmark.isHidden = !selected
        chooser.accessibilityLabel = name.capitalized
        chooser.accessibilityTraits = selected ? [.button, .selected] : .button
        chooser.accessibilityIdentifier = "voice.voice.\(name)"
        sample.accessibilityIdentifier = "voice.sample.\(name)"
        setNeedsUpdateProperties()
    }

    /// The sample button follows `VoicePreview`.
    override func updateProperties() {
        super.updateProperties()
        let preview = VoicePreview.shared
        let playing = preview.state == .playing(name)
        sample.configuration?.showsActivityIndicator = preview.state == .loading(name)
        sample.configuration?.image = UIImage(systemName: playing ? "stop.circle.fill" : "play.circle")
        sample.isEnabled = preview.available
        sample.accessibilityLabel = playing ? "Stop \(name.capitalized) sample" : "Play \(name.capitalized) sample"
    }
}

/// The name and checkmark as one plain button: dims while pressed.
private final class VoiceChooser: UIControl {
    override var isHighlighted: Bool {
        didSet { alpha = isHighlighted ? 0.5 : 1 }
    }
}
