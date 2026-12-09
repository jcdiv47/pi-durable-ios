import UIKit

/// M0's bare screen: the status, and in `stream` mode a key, a prompt and the streamed response.
final class M0ViewController: FormViewController {
    let model: AppModel
    private var keyDraft = "" { didSet { reload() } }
    private var prompt = "In about 150 words, explain why an AI agent running on a phone needs to survive being killed." { didSet { reload() } }

    init(model: AppModel) {
        self.model = model
        super.init()
        title = "Pi Durable · M0"
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    override func sections() -> [FormSection] {
        var sections = [FormSection(header: "Status", rows: [
            .text(model.status, id: "status").identifier("status"),
        ] + (model.mode != .stream ? [.text("Mode: \(model.mode.rawValue)", color: .secondaryLabel, id: "mode")] : []))]
        guard model.mode == .stream else { return sections }
        sections.append(keySection)
        sections.append(FormSection(header: "Prompt", rows: [
            .textView(id: "prompt", text: prompt, placeholder: "Prompt") { [weak self] in self?.prompt = $0 },
            .button(model.busy ? "Streaming…" : "Send", id: "send") { [weak self] in
                guard let self else { return }
                Task { await self.model.send(self.prompt) }
            }.enabled(!model.busy && model.ready && model.hasKey && !prompt.isEmpty),
        ]))
        var response: [FormRow] = []
        if model.thinkingChars > 0 {
            response.append(.text("Thought for \(model.thinkingChars) characters", color: .secondaryLabel, font: .preferredFont(forTextStyle: .caption1), id: "thinking"))
        }
        response.append(.custom(id: "response", make: { () -> SelectableLabel in
            let label = SelectableLabel()
            label.accessibilityIdentifier = "response"
            return label
        }, update: { [model] label in
            label.text = model.streamed.isEmpty ? "—" : model.streamed
        }))
        if let result = model.lastResult {
            response.append(.text(result, color: .secondaryLabel, font: .monospaced(.caption1), id: "result"))
        }
        sections.append(FormSection(header: "Response", rows: response))
        return sections
    }

    private var keySection: FormSection {
        let header = "\(model.providerName) API key"
        if model.hasKey {
            return FormSection(header: header, rows: [
                .text("Stored in the Keychain", symbol: "key.fill", tint: .tintColor),
                .button("Remove key", role: .destructive) { [weak self] in self?.model.removeKey() },
            ])
        }
        return FormSection(header: header, rows: [
            .textField(id: "key", placeholder: "sk-…", text: keyDraft, secure: true, autocapitalization: .none, autocorrection: false) { [weak self] in
                self?.keyDraft = $0
            },
            .button("Save to Keychain") { [weak self] in
                guard let self else { return }
                self.model.saveKey(self.keyDraft)
                self.keyDraft = ""
            }.enabled(!keyDraft.isEmpty),
        ])
    }
}
