import PiUI
import UIKit

/// Talk to Pi (`Route.voice`, `pidurable://voice`): starts listening when it opens, shows what was heard and said, and
/// links to the Pi conversation the requests went to. Approvals come up as the root's approval sheet, over this screen.
final class VoiceViewController: UIViewController {
    let store: ChatStore
    /// The conversation to talk in; nil starts a new one with the first thing said.
    let continuing: Int?
    private weak var router: ChatRouter?
    private var voice: RealtimeVoice { .shared }
    private let orb = VoiceOrbView()
    private let status = UILabel(font: .preferredFont(forTextStyle: .headline), lines: 0, alignment: .center)
    private let scroll = UIScrollView()
    private let turns = UIStackView(.vertical, spacing: 12)
    private var turnViews: [String: VoiceTurnView] = [:]
    private var lastTurn: String?
    private var lastPhase: RealtimeVoice.Phase?
    private lazy var conversationButton: UIButton = {
        let button = UIButton.glass("Conversation", symbol: "bubble.left.and.text.bubble.right", size: .large) { [weak self] in
            guard let self, let id = self.voice.conversationId else { return }
            self.router?.push(.conversation(id))
        }
        button.accessibilityIdentifier = "voice.conversation"
        return button
    }()
    private lazy var endButton: UIButton = {
        let button = UIButton.glass("End", symbol: "xmark", prominent: true, tint: .systemRed, size: .large) { [weak self] in self?.voice.end() }
        button.accessibilityIdentifier = "voice.end"
        return button
    }()
    private lazy var talkButton: UIButton = {
        let button = UIButton.glass("Talk", symbol: "waveform", prominent: true, size: .large) { [weak self] in
            guard let self else { return }
            Task { await self.voice.start(conversationId: self.voice.conversationId) }
        }
        button.accessibilityIdentifier = "voice.talk"
        return button
    }()

    init(store: ChatStore, router: ChatRouter, continuing: Int?) {
        self.store = store
        self.router = router
        self.continuing = continuing
        super.init(nibName: nil, bundle: nil)
        title = "Talk to Pi"
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = .systemBackground
        navigationItem.largeTitleDisplayMode = .never
        status.accessibilityIdentifier = "voice.status"

        orb.size(height: 220)
        let statusRow = UIView()
        statusRow.addSubview(status, insets: .init(top: 0, leading: 16, bottom: 0, trailing: 16))
        scroll.alwaysBounceVertical = true
        scroll.addSubview(turns, pinnedTo: scroll.contentLayoutGuide, insets: .init(top: 16, leading: 16, bottom: 16, trailing: 16))
        turns.widthAnchor.constraint(equalTo: scroll.frameLayoutGuide.widthAnchor, constant: -32).isActive = true
        let controls = UIStackView(.horizontal, spacing: 12, alignment: .center, [conversationButton, SpacerView(), endButton, talkButton])
        let controlsRow = UIView()
        controlsRow.addSubview(controls, insets: .init(top: 16, leading: 16, bottom: 16, trailing: 16))
        let column = UIStackView(.vertical, [orb, statusRow, scroll, controlsRow])
        view.addSubview(column, pinnedTo: view.safeAreaLayoutGuide, insets: .init(top: 12, leading: 0, bottom: 0, trailing: 0))
    }

    override func viewWillAppear(_ animated: Bool) {
        super.viewWillAppear(animated)
        if voice.phase == .off || voice.phase == .ended {
            let continuing = continuing
            Task { await voice.start(conversationId: continuing) }
        }
    }

    override func updateProperties() {
        super.updateProperties()
        let phase = voice.phase
        let activity: RealtimeVoice.Mode? = phase == .live ? voice.activity : nil
        orb.activity = activity

        let text = statusText(phase)
        if status.text != text {
            if status.text == nil {
                status.text = text
            } else {
                UIView.transition(with: status, duration: UIAccessibility.isReduceMotionEnabled ? 0.15 : 0.3, options: [.transitionCrossDissolve, .beginFromCurrentState]) {
                    self.status.text = text
                }
            }
        }
        status.textColor = phase == .ended && voice.endReason != nil ? .systemRed : .label

        if phase != lastPhase {
            if lastPhase != nil {
                if phase == .live { Haptics.impact(.medium) } else if phase == .ended { Haptics.impact(.light) }
            }
            lastPhase = phase
        }

        conversationButton.isHidden = voice.conversationId == nil
        let active = phase == .connecting || phase == .live
        endButton.isHidden = !active
        talkButton.isHidden = active
        talkButton.accessibilityHint = voice.conversationId == nil ? "Starts listening" : "Continues the same Pi conversation"

        show(voice.turns)
    }

    private func statusText(_ phase: RealtimeVoice.Phase) -> String {
        switch phase {
        case .off, .connecting: return "Connecting…"
        case .ended: return voice.endReason ?? "Ended"
        case .live:
            switch voice.activity {
            case .listening: return "Listening"
            case .hearing: return "Listening…"
            case .working: return voice.waitingForApproval ? "Waiting for your approval" : "Pi is working…"
            case .speaking: return "Speaking"
            }
        }
    }

    /// The turns, newest at the bottom: a new one scrolls into view, and the transcript stays at the bottom as it grows.
    private func show(_ list: [RealtimeVoice.Turn]) {
        let atBottom = scroll.contentOffset.y + scroll.bounds.height >= scroll.contentSize.height - scroll.adjustedContentInset.bottom - 24
        var views: [UIView] = []
        var kept: [String: VoiceTurnView] = [:]
        for turn in list {
            let view = turnViews[turn.id] ?? VoiceTurnView()
            view.set(turn)
            kept[turn.id] = view
            views.append(view)
        }
        turnViews = kept
        turns.setArranged(views)
        let last = list.last?.id
        guard last != lastTurn || atBottom else { return }
        let animate = last != lastTurn && lastTurn != nil
        lastTurn = last
        view.layoutIfNeeded()
        let bottom = max(-scroll.adjustedContentInset.top, scroll.contentSize.height - scroll.bounds.height + scroll.adjustedContentInset.bottom)
        let offset = CGPoint(x: 0, y: bottom)
        if animate {
            PiDesign.UIMotion.snappy { self.scroll.contentOffset = offset }
        } else {
            scroll.contentOffset = offset
        }
    }
}

/// One turn: what the user said, in a bubble on the trailing side; Pi's answer; or a note about a request to Pi.
private final class VoiceTurnView: UIView {
    private let bubble = UIView()
    private let userText = UILabel(lines: 0)
    private let piText = UILabel(lines: 0)
    private let noteIcon = UIImageView(symbol: "sparkle", style: .footnote, color: .secondaryLabel)
    private let noteSpinner = UIActivityIndicatorView(style: .medium)
    private let noteText = UILabel(font: .preferredFont(forTextStyle: .footnote), color: .secondaryLabel, lines: 3)
    private lazy var userRow = UIStackView(.horizontal, [SpacerView(minLength: 48), bubble])
    private lazy var noteRow = UIStackView(.horizontal, spacing: 6, alignment: .firstBaseline, [noteIcon, noteSpinner, noteText])

    init() {
        super.init(frame: .zero)
        bubble.backgroundColor = .tintColor.withAlphaComponent(0.15)
        bubble.layer.cornerRadius = 18
        bubble.layer.cornerCurve = .continuous
        bubble.addSubview(userText, insets: .init(top: 9, leading: 14, bottom: 9, trailing: 14))
        noteSpinner.transform = CGAffineTransform(scaleX: 0.6, y: 0.6)
        addFilling(UIStackView(.vertical, [userRow, piText, noteRow]))
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    override func tintColorDidChange() {
        super.tintColorDidChange()
        bubble.backgroundColor = tintColor.withAlphaComponent(0.15)
    }

    func set(_ turn: RealtimeVoice.Turn) {
        userRow.isHidden = turn.role != .user
        piText.isHidden = turn.role != .pi
        noteRow.isHidden = turn.role != .note
        switch turn.role {
        case .user:
            userText.text = turn.text.isEmpty ? "…" : turn.text
        case .pi:
            piText.text = turn.text
            piText.textColor = turn.pending ? .secondaryLabel : .label
        case .note:
            noteText.text = turn.text
            noteIcon.isHidden = turn.pending
            noteSpinner.isHidden = !turn.pending
            if turn.pending { noteSpinner.startAnimating() } else { noteSpinner.stopAnimating() }
        }
    }
}

/// A circle that breathes with the microphone while listening, spins while Pi works, and pulses while it speaks.
private final class VoiceOrbView: UIView {
    /// Nil while connecting or ended.
    var activity: RealtimeVoice.Mode? {
        didSet {
            guard activity != oldValue else { return }
            PiDesign.UIMotion.state { self.render() }
            updateLink()
        }
    }
    private let halo = CAShapeLayer()
    private let core = CAGradientLayer()
    private let coreMask = CAShapeLayer()
    private let arc = CAShapeLayer()
    private let side: CGFloat = 140
    private var link: CADisplayLink?
    /// The microphone's level, eased toward `RealtimeVoice.level` (`.smooth(duration: 0.12)`).
    private var level: CGFloat = 0
    private var lastFrame: CFTimeInterval?

    init() {
        super.init(frame: .zero)
        isAccessibilityElement = false
        accessibilityElementsHidden = true
        core.mask = coreMask
        arc.fillColor = nil
        arc.lineWidth = 4
        arc.lineCap = .round
        arc.strokeStart = 0
        arc.strokeEnd = 0.25
        for sublayer in [halo, core, arc] { layer.addSublayer(sublayer) }
        registerForTraitChanges([UITraitUserInterfaceStyle.self]) { (view: VoiceOrbView, _) in view.applyColors() }
        NotificationCenter.default.addObserver(self, selector: #selector(updateLink), name: UIAccessibility.reduceMotionStatusDidChangeNotification, object: nil)
        applyColors()
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    override func tintColorDidChange() {
        super.tintColorDidChange()
        applyColors()
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        let frame = CGRect(x: bounds.midX - side / 2, y: bounds.midY - side / 2, width: side, height: side)
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        for sublayer in [halo, core, arc] {
            sublayer.bounds = CGRect(origin: .zero, size: frame.size)
            sublayer.position = CGPoint(x: frame.midX, y: frame.midY)
        }
        halo.path = UIBezierPath(ovalIn: halo.bounds).cgPath
        coreMask.frame = core.bounds
        coreMask.path = UIBezierPath(ovalIn: core.bounds).cgPath
        // A ring 18 points outside the orb; a quarter of it shows, and spins.
        arc.path = UIBezierPath(ovalIn: arc.bounds.insetBy(dx: -18, dy: -18)).cgPath
        render()
        CATransaction.commit()
    }

    override func didMoveToWindow() {
        super.didMoveToWindow()
        updateLink()
    }

    private func applyColors() {
        let tint = tintColor.resolvedColor(with: traitCollection)
        halo.fillColor = tint.withAlphaComponent(activity == nil ? 0.08 : 0.15).cgColor
        // `Color.gradient`: the color, a little lighter at the top.
        core.colors = [tint.lighter(by: 0.12).cgColor, tint.cgColor]
        arc.strokeColor = tint.cgColor
    }

    /// Frames while something moves: an activity and a window; with Reduce Motion only the level moves the orb.
    @objc private func updateLink() {
        let running = window != nil && activity != nil
        if running, link == nil {
            let link = CADisplayLink(target: DisplayLinkTarget(self), selector: #selector(DisplayLinkTarget.tick))
            link.add(to: .main, forMode: .common)
            self.link = link
            lastFrame = nil
        } else if !running, let link {
            link.invalidate()
            self.link = nil
        }
    }

    fileprivate func tick(_ timestamp: CFTimeInterval) {
        let elapsed = lastFrame.map { timestamp - $0 } ?? 0
        lastFrame = timestamp
        let target = CGFloat(RealtimeVoice.shared.level)
        level += (target - level) * CGFloat(min(1, elapsed / 0.12))
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        render(at: timestamp)
        CATransaction.commit()
    }

    private func render(at time: TimeInterval = CACurrentMediaTime()) {
        applyColors()
        let reduceMotion = UIAccessibility.isReduceMotionEnabled
        core.opacity = activity == nil ? 0.35 : 1
        arc.isHidden = activity != .working
        let haloScale: CGFloat, coreScale: CGFloat
        switch activity {
        case .hearing, .listening:
            coreScale = 0.85 + level * 0.25
            haloScale = 1 + level * 0.45
        case .speaking:
            coreScale = reduceMotion ? 1 : 0.95 + 0.05 * sin(time * 6)
            haloScale = reduceMotion ? 1.15 : 1.1 + 0.08 * sin(time * 3)
        case .working, nil:
            coreScale = 0.85
            haloScale = 1
        }
        halo.setAffineTransform(CGAffineTransform(scaleX: haloScale, y: haloScale))
        core.setAffineTransform(CGAffineTransform(scaleX: coreScale, y: coreScale))
        let spin = reduceMotion ? 0 : time.truncatingRemainder(dividingBy: 1.2) / 1.2 * 2 * .pi
        arc.setAffineTransform(CGAffineTransform(rotationAngle: spin))
    }
}

/// The display link's target, so the link doesn't keep the orb alive.
private final class DisplayLinkTarget: NSObject {
    weak var orb: VoiceOrbView?

    init(_ orb: VoiceOrbView) { self.orb = orb }

    @MainActor @objc func tick(_ link: CADisplayLink) {
        orb?.tick(link.timestamp)
    }
}
