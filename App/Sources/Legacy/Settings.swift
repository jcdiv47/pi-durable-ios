import SwiftUI
import UniformTypeIdentifiers

// LEGACY: SwiftUI types from the Settings screens that SwiftUI screens not yet migrated still use (ChatRootView,
// SurfacesView, MCPSettingsView, ConversationView). Moved here unchanged; delete once nothing uses them.

/// A Settings index row: a tinted symbol, a title and an optional value on the trailing side.
struct SettingsRow<Value: View>: View {
    let title: String
    let systemImage: String
    let tint: Color
    let value: Value

    init(_ title: String, systemImage: String, tint: Color, @ViewBuilder value: () -> Value) {
        self.title = title
        self.systemImage = systemImage
        self.tint = tint
        self.value = value()
    }

    var body: some View {
        LabeledContent {
            value
        } label: {
            Label {
                Text(title)
            } icon: {
                SettingsIcon(systemImage: systemImage, tint: tint)
            }
        }
    }
}

/// A white symbol on a colored rounded square, as iOS Settings draws its rows' icons. Scales with Dynamic Type.
struct SettingsIcon: View {
    let systemImage: String
    let tint: Color
    @ScaledMetric private var size: CGFloat

    init(systemImage: String, tint: Color, size: CGFloat = 30) {
        self.systemImage = systemImage
        self.tint = tint
        _size = ScaledMetric(wrappedValue: size, relativeTo: .body)
    }

    var body: some View {
        Image(systemName: systemImage)
            .font(.system(size: size * 0.53, weight: .semibold))
            .symbolRenderingMode(.monochrome)
            .foregroundStyle(.white)
            .frame(width: size, height: size)
            .background(tint.gradient, in: .rect(cornerRadius: size * 0.26, style: .continuous))
            .accessibilityHidden(true)
    }
}

extension SettingsRow where Value == EmptyView {
    init(_ title: String, systemImage: String, tint: Color) {
        self.init(title, systemImage: systemImage, tint: tint) { EmptyView() }
    }
}

/// A tool's approval policy: Allow, Ask or Never. A row with the description's first line and the policy; it opens
/// the tool's page, which has the whole description (written for the model, so often long) and the choice.
struct ToolPolicyPicker: View {
    let store: ChatStore
    let tool: ToolInfo
    /// Shown instead of the name, such as an MCP tool's own name without its server prefix.
    var title: String?

    var body: some View {
        NavigationLink {
            ToolPolicyView(store: store, name: tool.name, title: title ?? tool.name)
        } label: {
            // Centred, so the policy sits level with the chevron the list draws in the row's middle.
            HStack(spacing: 12) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(title ?? tool.name).font(.body.monospaced())
                    Text(tool.description).font(.caption).foregroundStyle(.secondary).lineLimit(1)
                }
                Spacer(minLength: 0)
                Text(ToolPolicy.name(tool.policy))
                    .foregroundStyle(tool.policy == "ask" ? AnyShapeStyle(.orange) : AnyShapeStyle(.secondary))
            }
        }
        .accessibilityIdentifier("tool.\(tool.name)")
    }
}

/// One tool: its policy, then its whole description.
struct ToolPolicyView: View {
    let store: ChatStore
    let name: String
    let title: String

    /// Read from the store, so the choice shows once `setPolicy` has refreshed the tools.
    private var tool: ToolInfo? { store.tools.first { $0.name == name } }

    var body: some View {
        Form {
            if let tool {
                Section {
                    Picker("Approval", selection: Binding(get: { tool.policy }, set: { policy in Task { await store.setPolicy(policy, for: name) } })) {
                        ForEach(ToolPolicy.all, id: \.self) { policy in
                            Text(ToolPolicy.name(policy)).tag(policy)
                        }
                    }
                    .pickerStyle(.segmented)
                    .listRowBackground(Color.clear)
                    .listRowInsets(EdgeInsets())
                } footer: {
                    Text(ToolPolicy.explanation(tool.policy))
                }
                Section("What Pi Is Told") {
                    Text(tool.description)
                        .font(.callout)
                        .textSelection(.enabled)
                }
            }
        }
        .navigationTitle(title)
        .navigationBarTitleDisplayMode(.inline)
    }
}

/// A conversation as a Markdown file for `ShareLink`; the file is written when the share sheet asks for it.
struct ConversationMarkdown: Transferable {
    let id: Int
    let title: String

    static var transferRepresentation: some TransferRepresentation {
        FileRepresentation(exportedContentType: UTType("net.daringfireball.markdown") ?? .plainText) { export in
            SentTransferredFile(try await ChatStore.ready().markdownFile(export.id))
        }
        .suggestedFileName { "\($0.title).md" }
    }
}

extension View {
    /// Asks before deleting `meta`'s conversation; `deleted` runs once it is gone (a conversation's own view pops itself).
    func deleteConversationDialog(_ meta: Binding<ConversationMeta?>, store: ChatStore, deleted: @escaping () -> Void = {}) -> some View {
        // An alert, not a confirmation dialog: these views attach it to a whole list, and iOS 26 draws a confirmation
        // dialog there as a popover pointing at the list's middle, whichever row was swiped, with no Cancel.
        alert(
            "Delete “\(meta.wrappedValue?.title ?? "")”?",
            isPresented: Binding(get: { meta.wrappedValue != nil }, set: { if !$0 { meta.wrappedValue = nil } }),
            presenting: meta.wrappedValue
        ) { target in
            Button("Delete", role: .destructive) {
                Task {
                    await store.delete(target.id)
                    deleted()
                }
            }
            Button("Cancel", role: .cancel) {}
        } message: { _ in
            Text("Pi stops its work and scheduled tasks, takes its widgets off the Home Screen, and removes its attachments and voice recordings. This can't be undone; archive it instead to keep it.")
        }
    }
}
