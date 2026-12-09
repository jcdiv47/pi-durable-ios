import PiRuntime
import PiUI
import SwiftUI

// LEGACY (Conversation agent): SwiftUI pieces of the conversation's files that SwiftUI screens outside its scope still
// use, moved here unchanged so they keep compiling until those screens are UIKit. Delete after the merge.

/// A surface drawn in the chat: a card as is, a widget in each of its families, side by side.
/// Used by `ApprovalSheet` (ChatRootView.swift); UIKit code uses `SurfaceStripView`.
struct SurfaceStrip: View {
    let surface: SurfaceRef
    let store: ChatStore
    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        let spec = surface.parsed
        if spec.families == [.card] {
            // A card alone fills the column, like the chat's result cards.
            FramedSurface(spec: spec, family: .card, appearance: colorScheme == .dark ? .dark : .light, data: store.surfaceData, fill: true)
                .task { await store.refreshSurfaceData() }
                .accessibilityIdentifier("surface.\(surface.id)")
        } else {
            strip(spec)
        }
    }

    private func strip(_ spec: SurfaceSpec) -> some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(alignment: .top, spacing: 10) {
                ForEach(spec.families) { family in
                    VStack(alignment: .leading, spacing: 4) {
                        FramedSurface(spec: spec, family: family, appearance: colorScheme == .dark ? .dark : .light, data: store.surfaceData)
                        if family != .card {
                            Text(family.displayName).font(.caption2).foregroundStyle(.secondary)
                        }
                    }
                }
            }
        }
        .scrollClipDisabled()
        .task { await store.refreshSurfaceData() }
        .accessibilityIdentifier("surface.\(surface.id)")
    }
}

/// Settings › Usage: what the model answers of a month cost, across conversations, and by model.
/// Used by `SettingsView` (SettingsView.swift); UIKit code uses `UsageSettingsViewController`.
struct UsageSettingsView: View {
    @Bindable var store: ChatStore
    /// Months back from this one: 0 is this month.
    @State private var monthsBack = 0
    @State private var totals: SpendTotals?
    @State private var loading = true

    static func month(_ monthsBack: Int, from now: Date = .now) -> DateInterval {
        UsageSettingsViewController.month(monthsBack, from: now)
    }

    private var interval: DateInterval { Self.month(monthsBack) }

    var body: some View {
        Form {
            Section {
                LabeledContent("Cost", value: totals.map { UsageFormat.cost($0.cost) } ?? "—")
                LabeledContent("Tokens Sent", value: totals.map { UsageFormat.tokens($0.input) } ?? "—")
                LabeledContent("Tokens Received", value: totals.map { UsageFormat.tokens($0.output) } ?? "—")
                LabeledContent("Conversations", value: totals.map { "\($0.conversations)" } ?? "—")
            } header: {
                HStack {
                    Text(interval.start.formatted(.dateTime.month(.wide).year()))
                    Spacer()
                    if loading { ProgressView().controlSize(.small) }
                }
            } footer: {
                Text("Costs are estimates from each model's list prices; models without prices count tokens only. Archived conversations count, deleted ones don't. Tokens sent include cached ones.")
            }
            .monospacedDigit()
            if let totals, !totals.models.isEmpty {
                Section("By Model") {
                    ForEach(totals.models, id: \.model) { model in
                        LabeledContent {
                            Text(model.cost > 0 ? UsageFormat.cost(model.cost) : "\(UsageFormat.tokens(model.input + model.output)) tokens")
                                .monospacedDigit()
                        } label: {
                            Text(UsageFormat.modelName(model.model, store: store))
                            Text("\(UsageFormat.tokens(model.input)) in · \(UsageFormat.tokens(model.output)) out").monospacedDigit()
                        }
                    }
                }
            }
        }
        .navigationTitle("Usage")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItemGroup(placement: .topBarTrailing) {
                Button("Earlier Month", systemImage: "chevron.left") { monthsBack += 1 }
                Button("Later Month", systemImage: "chevron.right") { monthsBack -= 1 }
                    .disabled(monthsBack == 0)
            }
        }
        .task(id: monthsBack) {
            loading = true
            let found = await store.spending(interval)
            guard !Task.isCancelled else { return }
            totals = found
            loading = false
        }
        .refreshable { totals = await store.spending(interval) }
    }
}

/// The page a sent message's skill chip opens (`SentSkillChipView`), in a sheet with Done: the SwiftUI
/// `SkillDetailView` until Settings › Skills has a UIKit skill page. Replace with that page after the merge.
@MainActor
func skillDetailSheet(store: ChatStore, skill: SkillLibrary.Skill) -> UIViewController {
    UIHostingController(rootView: SkillDetailSheet(store: store, skill: skill).environment(\.openURL, OpenURLAction { url in
        ChatRouter.openLink(url)
        return .handled
    }))
}

private struct SkillDetailSheet: View {
    let store: ChatStore
    let skill: SkillLibrary.Skill
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            SkillDetailView(store: store, skill: skill)
                .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } } }
        }
    }
}
