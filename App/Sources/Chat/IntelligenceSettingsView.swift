import PiRuntime
import UIKit

/// Settings › Apple Intelligence: whether the on-device model can run, the
/// `apple/on-device` model in the picker, and the cheap jobs it does for the app.
final class IntelligenceSettingsViewController: FormViewController {
    let store: ChatStore

    init(store: ChatStore) {
        self.store = store
        super.init()
        title = "Apple Intelligence"
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    override func viewWillAppear(_ animated: Bool) {
        super.viewWillAppear(animated)
        Task { await store.applyIntelligence() }
    }

    override func sections() -> [FormSection] {
        let available = store.intelligenceStatus == .available
        let model: FormRow = if let model = store.models.first(where: { $0.provider == "apple" }) {
            .value(model.name, "\(Int(model.contextWindow).formatted()) tokens", id: "model")
        } else {
            .text("Not available on this iPhone right now.", color: .secondaryLabel, id: "model")
        }
        return [
            FormSection(id: "status", footer: .plain(store.intelligenceStatus.explanation), rows: [
                .settingsLines(id: "status", [SettingsLine("On-Device Model")],
                               value: SettingsLine(available ? "Ready" : "Unavailable", color: available ? .systemGreen : .secondaryLabel)),
            ]),
            FormSection(header: "On This iPhone", footer: "New conversations get a short title, and when a long answer finishes while you're away, its notification shows a summary. Both run on the device. When the model is unavailable, Pi uses the first line instead.", rows: [
                .toggle("Conversation Titles", isOn: store.intelligenceTitles) { [weak self] in self?.store.intelligenceTitles = $0 }
                    .enabled(available).identifier("intelligence.titles"),
                .toggle("Notification Summaries", isOn: store.intelligenceSummaries) { [weak self] in self?.store.intelligenceSummaries = $0 }
                    .enabled(available).identifier("intelligence.summaries"),
            ]),
            FormSection(header: "Chat Model", footer: "Choose it in a conversation's model picker for private answers that work offline. It has no tools: it can't read your calendar or health data, search the web or make widgets. Switch the conversation to a cloud model for those.",
                        rows: [model]),
        ]
    }
}
