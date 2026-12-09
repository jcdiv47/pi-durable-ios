import UIKit

/// Where a Talk to Pi session starts in a conversation, as a call reads in the Phone app: when, how long it takes to
/// play, and Play for all its lines in turn. A rule across the transcript, so the spoken part reads apart from the typed
/// one.
final class VoiceSessionHeaderView: UIView {
    private(set) var session = ""
    private var date: Date?
    private var lines: [DisplayVoice] = []
    private let icon = UIImageView(symbol: "waveform", style: .caption1, weight: .medium, color: .tintColor)
    private let title = UILabel(nil, font: UIFont.preferred(.caption1, weight: .medium).monospacedDigits(), color: .secondaryLabel)
    private let play = UIButton(configuration: .plain())
    private var animating = false

    private var playback: VoicePlayback { .shared }
    private var key: VoicePlayback.Key { .init(session: session) }

    init() {
        super.init(frame: .zero)
        var config = UIButton.Configuration.plain()
        config.contentInsets = .zero
        config.preferredSymbolConfigurationForImage = .init(font: .preferred(.caption1, weight: .medium))
        config.symbolContentTransition = UISymbolContentTransition(.replace)
        config.cornerStyle = .capsule
        play.configuration = config
        play.size(width: 26, height: 26)
        play.accessibilityIdentifier = "voice.session.play"
        play.addAction(UIAction { [weak self] _ in
            guard let self else { return }
            self.playback.toggle(self.key, lines: self.lines.filter(VoicePlayback.playable))
        }, for: .primaryActionTriggered)
        icon.isAccessibilityElement = false
        let center = UIStackView(.horizontal, spacing: 6, alignment: .center, [icon, title, play])
        center.hugging(.horizontal)
        let leading = Self.rule(), trailing = Self.rule()
        let row = UIStackView(.horizontal, spacing: 8, alignment: .center, [leading, center, trailing])
        leading.widthAnchor.constraint(equalTo: trailing.widthAnchor).isActive = true
        addSubview(row, insets: .init(top: 4, leading: 0, bottom: 4, trailing: 0))
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    private static func rule() -> UIView {
        let rule = UIView()
        rule.backgroundColor = .separator
        rule.size(height: 1)
        return rule
    }

    func set(session: String, date: Date?, lines: [DisplayVoice]) {
        guard session != self.session || date != self.date || lines != self.lines else { return }
        self.session = session
        self.date = date
        self.lines = lines
        setNeedsUpdateProperties()
    }

    override func tintColorDidChange() {
        super.tintColorDidChange()
        play.configuration?.background.backgroundColor = tintColor.withAlphaComponent(0.15)
        play.configuration?.baseForegroundColor = tintColor
    }

    override func didMoveToWindow() {
        super.didMoveToWindow()
        tintColorDidChange()
    }

    override func updateProperties() {
        super.updateProperties()
        let live = RealtimeVoice.shared.liveSession == session || RealtimeVoice.shared.recordingSession == session
        let playable = lines.filter(VoicePlayback.playable)
        let playing = playback.isPlaying(key)
        title.text = Self.title(date: date, playable: playable, live: live)
        play.isHidden = playable.isEmpty || live
        play.configuration?.image = UIImage(systemName: playing ? "stop.fill" : "play.fill")
        play.accessibilityLabel = playing ? "Stop" : "Play the conversation"
        let animate = playing || live
        if animate != animating {
            animating = animate
            if animate { icon.addSymbolEffect(.variableColor.iterative) } else { icon.removeAllSymbolEffects() }
        }
    }

    private static func title(date: Date?, playable: [DisplayVoice], live: Bool) -> String {
        var parts = [live ? "Talking to Pi" : "Voice"]
        if let date { parts.append(date.formatted(date: .omitted, time: .shortened)) }
        // How long Play takes: the lines, without the waits between them.
        let ms = playable.reduce(0) { $0 + max(0, ($1.endMs ?? 0) - ($1.startMs ?? 0)) }
        if ms > 0, !live { parts.append(Duration.milliseconds(ms).formatted(.time(pattern: .minuteSecond))) }
        return parts.joined(separator: " · ")
    }
}

/// A line said in a voice session. The user's sits on the right, where their messages go, but outlined, as it was
/// spoken, not typed; the voice's is small and grey on the left, as Pi's written answer, when there is one, says more.
/// With a recording, tapping either plays it.
final class VoiceLineView: UIView {
    private(set) var text: String
    private(set) var voice: DisplayVoice
    private let control = UIControl()
    private let bubble = UIView()
    private let icon = UIImageView()
    private let label = UILabel(nil, lines: 0)
    private var playback: VoicePlayback { .shared }
    private var key: VoicePlayback.Key { .init(session: voice.session, line: voice) }
    private var isUser: Bool { voice.role == "user" }

    init(text: String, voice: DisplayVoice) {
        self.text = text
        self.voice = voice
        super.init(frame: .zero)
        icon.preferredSymbolConfiguration = .init(font: .preferredFont(forTextStyle: .caption1))
        icon.contentMode = .center
        icon.size(width: 14)
        icon.hugging(.vertical)
        let row = UIStackView(.horizontal, spacing: 7, alignment: .firstBaseline, [icon, label])
        row.isUserInteractionEnabled = false
        control.on(.touchUpInside) { [weak self] in self?.play() }
        control.isAccessibilityElement = true
        control.accessibilityTraits = .button
        if isUser {
            bubble.layer.cornerRadius = Self.radius
            bubble.layer.cornerCurve = .continuous
            bubble.layer.borderWidth = 1
            bubble.isUserInteractionEnabled = false
            bubble.addSubview(row, insets: .init(top: 9, leading: 14, bottom: 9, trailing: 14))
            control.addFilling(bubble)
            control.translatesAutoresizingMaskIntoConstraints = false
            addSubview(control)
            NSLayoutConstraint.activate([
                control.topAnchor.constraint(equalTo: topAnchor),
                control.bottomAnchor.constraint(equalTo: bottomAnchor),
                control.trailingAnchor.constraint(equalTo: trailingAnchor),
                control.leadingAnchor.constraint(greaterThanOrEqualTo: leadingAnchor, constant: 48),
            ])
        } else {
            label.font = .preferredFont(forTextStyle: .subheadline)
            label.textColor = .secondaryLabel
            control.addSubview(row, insets: .zero)
            addFilling(control)
        }
        set(text: text, voice: voice)
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    private static let radius: CGFloat = 18

    func set(text: String, voice: DisplayVoice) {
        self.text = text
        self.voice = voice
        label.text = text
        setNeedsUpdateProperties()
    }

    override func tintColorDidChange() {
        super.tintColorDidChange()
        icon.tintColor = tintColor
        guard isUser else { return }
        bubble.backgroundColor = tintColor.withAlphaComponent(0.08)
        bubble.layer.borderColor = tintColor.withAlphaComponent(0.45).resolvedColor(with: traitCollection).cgColor
    }

    override func didMoveToWindow() {
        super.didMoveToWindow()
        tintColorDidChange()
    }

    override func updateProperties() {
        super.updateProperties()
        let playable = VoicePlayback.playable(voice)
        let playing = playback.isPlaying(key)
        let symbol = playing ? "stop.fill" : playable ? "play.fill" : isUser ? "waveform" : "speaker.wave.2"
        if let image = UIImage(systemName: symbol) {
            if icon.image == nil || window == nil { icon.image = image } else { icon.setSymbolImage(image, contentTransition: .replace) }
        }
        control.isEnabled = playable
        control.accessibilityLabel = isUser ? "You said: \(text)" : "Pi said: \(text)"
        control.accessibilityHint = playable ? (isUser ? "Plays what you said" : "Plays what Pi said") : nil
        control.accessibilityTraits = playable ? .button : [.button, .notEnabled]
    }

    private func play() {
        playback.toggle(key, lines: [voice])
    }
}

/// A request the voice handed to Pi: the voice model's wording, not the user's, so not a bubble, but small, under what
/// the user said, with Pi's work and answer after it.
final class VoiceHandoffView: UIView {
    private let label = SelectableLabel(font: .preferredFont(forTextStyle: .footnote), color: .secondaryLabel)
    private let icon = UIImageView(symbol: "arrow.turn.down.right", style: .footnote, color: .tintColor)
    private(set) var text = ""

    init(text: String) {
        super.init(frame: .zero)
        icon.isAccessibilityElement = false
        let row = UIStackView(.horizontal, spacing: 6, alignment: .firstBaseline, [icon, label])
        addFilling(row)
        isAccessibilityElement = true
        accessibilityIdentifier = "voice.handoff"
        set(text: text)
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    func set(text: String) {
        guard text != self.text || label.attributedText.length == 0 else { return }
        self.text = text
        let body = UIFont.preferredFont(forTextStyle: .footnote)
        let attributed = NSMutableAttributedString(string: "Asked Pi:",
                                                   attributes: [.font: body.withWeight(.semibold), .foregroundColor: UIColor.secondaryLabel])
        attributed.append(NSAttributedString(string: " \(text)", attributes: [.font: body, .foregroundColor: UIColor.secondaryLabel]))
        label.attributedText = attributed
        accessibilityLabel = "Asked Pi: \(text)"
    }
}

/// Stops recording playback the moment a back swipe starts, edge or content, even one the user then lets go of: the
/// voice should not carry on over the screen being left. Adds one shared target to the navigation controller's pop
/// gestures (UIKit ignores a pair added twice).
@MainActor
enum BackSwipeStopsPlayback {
    static func install(on navigation: UINavigationController?) {
        guard let navigation else { return }
        for gesture in [navigation.interactivePopGestureRecognizer, navigation.interactiveContentPopGestureRecognizer].compactMap({ $0 }) {
            gesture.addTarget(Target.shared, action: #selector(Target.swiped(_:)))
        }
    }

    @MainActor
    final class Target: NSObject {
        static let shared = Target()

        @objc func swiped(_ gesture: UIGestureRecognizer) {
            if gesture.state == .began { VoicePlayback.shared.stop() }
        }
    }
}
