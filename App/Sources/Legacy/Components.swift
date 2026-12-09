import Charts
import MapKit
import Photos
import PiUI
import SwiftUI

// LEGACY (Components agent): the chat components' SwiftUI versions, moved here unchanged so the SwiftUI screens that
// still use them keep compiling while the migration lands. Their UIKit versions live where these did. Delete this file
// once nothing references these types.

/// Assistant text as Markdown blocks: Foundation parses it (CommonMark with GitHub tables), SwiftUI lays out each block.
/// A single newline is a line break, as people and models write chat; inline styles and links stay attributed text.
struct MarkdownText: View {
    let source: String

    var body: some View {
        MarkdownBlocks(blocks: MarkdownDocument.blocks(source), depth: 0)
            .textSelection(.enabled)
            .frame(maxWidth: .infinity, alignment: .leading)
    }
}

extension MarkdownBlock.ColumnAlignment {
    var alignment: HorizontalAlignment { self == .leading ? .leading : self == .center ? .center : .trailing }
}

private struct MarkdownBlocks: View {
    let blocks: [MarkdownBlock]
    let depth: Int

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            ForEach(Array(blocks.enumerated()), id: \.offset) { _, block in
                MarkdownBlockView(block: block, depth: depth)
            }
        }
    }
}

private struct MarkdownBlockView: View {
    let block: MarkdownBlock
    let depth: Int

    var body: some View {
        switch block {
        case let .paragraph(text):
            Text(text).fixedSize(horizontal: false, vertical: true)
        case let .heading(level, text):
            Text(text)
                .font(level == 1 ? .title2.bold() : level == 2 ? .title3.bold() : .headline)
                .padding(.top, depth == 0 ? 4 : 0)
        case let .code(code, language):
            CodeBlockView(code: code, language: language)
        case let .quote(blocks):
            HStack(alignment: .top, spacing: 10) {
                Capsule().fill(.tertiary).frame(width: 3)
                MarkdownBlocks(blocks: blocks, depth: depth + 1).foregroundStyle(.secondary)
            }
            .fixedSize(horizontal: false, vertical: true)
        case let .list(ordered, start, items):
            VStack(alignment: .leading, spacing: 6) {
                ForEach(Array(items.enumerated()), id: \.offset) { index, item in
                    HStack(alignment: .firstTextBaseline, spacing: 8) {
                        Text(ordered ? "\(start + index)." : depth.isMultiple(of: 2) ? "•" : "◦")
                            .monospacedDigit()
                            .foregroundStyle(.secondary)
                            .frame(minWidth: ordered ? 20 : 12, alignment: .trailing)
                        MarkdownBlocks(blocks: item, depth: depth + 1)
                    }
                }
            }
        case let .table(alignments, rows):
            PiTable(header: rows.first ?? [], rows: Array(rows.dropFirst()), alignments: alignments.map(\.alignment))
        case .rule:
            Divider().padding(.vertical, 4)
        }
    }
}

private struct CodeBlockView: View {
    let code: String
    let language: String?
    @State private var copied = false

    var body: some View {
        if language == "diff" || language == "patch" || (language == nil && DiffView.looksLikeDiff(code)) {
            DiffView(code)
        } else {
            block(language: language)
        }
    }

    private func block(language: String?) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack {
                Text(language ?? "code").font(PiDesign.Typeface.codeSmall).foregroundStyle(.secondary)
                Spacer()
                Button {
                    UIPasteboard.general.string = code
                    copied = true
                    Task {
                        try? await Task.sleep(for: .seconds(1.5))
                        copied = false
                    }
                } label: {
                    Image(systemName: copied ? "checkmark" : "doc.on.doc").font(.caption).contentTransition(.symbolEffect(.replace))
                }
                .buttonStyle(.plain)
                .foregroundStyle(.secondary)
                .accessibilityLabel("Copy code")
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 7)
            .background(PiDesign.Palette.sunken)
            Rectangle().fill(PiDesign.Palette.hairline).frame(height: 1)
            ScrollView(.horizontal, showsIndicators: false) {
                Text(code).font(PiDesign.Typeface.code).padding(12).textSelection(.enabled)
            }
        }
        .clipShape(.rect(cornerRadius: PiDesign.Radius.control, style: .continuous))
        .piSurface(.flat, radius: PiDesign.Radius.control)
    }
}

// MARK: - Shimmer

/// A label with a light sweeping across it while something is under way ("Thinking", "Working 8s"). Plain text when
/// inactive or with Reduce Motion on.
struct ShimmerText: View {
    let text: String
    var active = true
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        let label = Text(text)
        if active, !reduceMotion {
            label
                .foregroundStyle(.secondary)
                .overlay {
                    TimelineView(.animation(minimumInterval: 1 / 30)) { context in
                        let phase = context.date.timeIntervalSinceReferenceDate.truncatingRemainder(dividingBy: 1.8) / 1.8
                        GeometryReader { geometry in
                            let width = max(geometry.size.width, 1)
                            LinearGradient(colors: [.clear, .primary.opacity(0.85), .clear], startPoint: .leading, endPoint: .trailing)
                                .frame(width: width * 0.5)
                                .offset(x: -width * 0.5 + phase * width * 1.5)
                        }
                    }
                    .mask(label)
                    .allowsHitTesting(false)
                }
                .accessibilityLabel(text)
        } else {
            label
        }
    }
}

/// The status's symbol, or a small spinner while running.
struct ToolStatusIcon: View {
    let status: ToolStatus

    var body: some View {
        Group {
            if status == .running {
                ProgressView().controlSize(.mini)
            } else {
                Image(systemName: status.symbol)
                    .foregroundStyle(Color(uiColor: status.tint))
                    .contentTransition(.symbolEffect(.replace))
            }
        }
        .frame(width: 18, height: 18)
        .accessibilityLabel(status.label)
    }
}

// MARK: - Tool chips

/// One tool call as a compact chip: what kind of tool, its name, and its status. A running stretch of work shows these
/// in a row, so the steps can be followed without opening it.
struct ToolChip: View {
    let name: String
    let status: ToolStatus

    var body: some View {
        let title = ToolTitles.title(for: name)
        HStack(spacing: 6) {
            Image(systemName: title.symbol)
                .font(.caption2.weight(.semibold))
                .foregroundStyle(Color(uiColor: title.tint))
            Text(name)
                .font(PiDesign.Typeface.codeSmall)
                .lineLimit(1)
            ToolStatusIcon(status: status)
                .font(.caption2)
                .scaleEffect(0.85)
        }
        .padding(.leading, 9)
        .padding(.trailing, 5)
        .padding(.vertical, 4)
        .background(PiDesign.Palette.sunken, in: .rect(cornerRadius: PiDesign.Radius.chip, style: .continuous))
        .overlay {
            RoundedRectangle(cornerRadius: PiDesign.Radius.chip, style: .continuous)
                .strokeBorder(status == .failed ? PiDesign.Palette.danger.opacity(0.4) : PiDesign.Palette.hairline, lineWidth: 1)
        }
        .animation(PiDesign.Motion.state, value: status)
        .accessibilityElement(children: .combine)
    }
}

struct ToolChips: View {
    let chips: [(id: String, name: String, status: ToolStatus)]

    var body: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 6) {
                ForEach(chips, id: \.id) { chip in
                    ToolChip(name: chip.name, status: chip.status)
                        .transition(.scale(scale: 0.9).combined(with: .opacity))
                }
            }
        }
        .scrollClipDisabled()
        .accessibilityIdentifier("work.chips")
    }
}

struct ContextCards: View {
    let sources: [ContextSource]
    @Environment(\.openURL) private var openURL

    var body: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                ForEach(sources) { source in
                    if let url = source.url {
                        Button { openURL(url) } label: { card(source) }
                            .buttonStyle(.plain)
                            .accessibilityAddTraits(.isLink)
                    } else {
                        card(source)
                    }
                }
            }
        }
        .scrollClipDisabled()
        .accessibilityIdentifier("work.context")
    }

    private func card(_ source: ContextSource) -> some View {
        HStack(spacing: 10) {
            Image(systemName: source.symbol)
                .font(.footnote.weight(.semibold))
                .foregroundStyle(Color(uiColor: source.tint))
                .frame(width: 28, height: 28)
                .background(Color(uiColor: source.tint).opacity(0.14), in: .rect(cornerRadius: PiDesign.Radius.chip, style: .continuous))
            VStack(alignment: .leading, spacing: 1) {
                Text(source.title).font(.footnote.weight(.semibold)).lineLimit(1)
                Text(source.subtitle ?? source.kind).font(.caption2).foregroundStyle(.secondary).lineLimit(1)
            }
        }
        .frame(maxWidth: 200, alignment: .leading)
        .padding(.leading, 6)
        .padding(.trailing, 12)
        .padding(.vertical, 6)
        .piSurface(.flat, radius: PiDesign.Radius.control)
        .accessibilityElement(children: .combine)
        .accessibilityLabel("\(source.kind): \(source.title)")
    }
}

// MARK: - Diff

/// A unified diff, line by line: added and removed lines washed green and red, hunk headers in the accent, and the old
/// and new line numbers in a gutter.
struct DiffView: View {
    let lines: [Line]

    struct Line: Hashable {
        enum Kind { case header, hunk, added, removed, context }
        let kind: Kind
        let text: String
        let old: Int?
        let new: Int?
    }

    init(_ text: String) {
        lines = Self.parse(text)
    }

    /// Whether a tool's output or a code block reads as a unified diff.
    static func looksLikeDiff(_ text: String) -> Bool {
        let lines = text.split(separator: "\n", omittingEmptySubsequences: false).prefix(400)
        guard lines.contains(where: { $0.hasPrefix("@@ ") }) else { return false }
        return lines.contains { ($0.hasPrefix("+") && !$0.hasPrefix("+++")) || ($0.hasPrefix("-") && !$0.hasPrefix("---")) }
    }

    static func parse(_ text: String) -> [Line] {
        var old = 0
        var new = 0
        var inHunk = false
        return text.split(separator: "\n", omittingEmptySubsequences: false).map { substring in
            let line = String(substring)
            if line.hasPrefix("@@") {
                // @@ -12,7 +12,9 @@
                let parts = line.split(separator: " ")
                if parts.count > 2 {
                    old = Int(parts[1].dropFirst().split(separator: ",").first ?? "") ?? 0
                    new = Int(parts[2].dropFirst().split(separator: ",").first ?? "") ?? 0
                }
                inHunk = true
                return Line(kind: .hunk, text: line, old: nil, new: nil)
            }
            if !inHunk || line.hasPrefix("diff ") || line.hasPrefix("index ") || line.hasPrefix("+++ ") || line.hasPrefix("--- ") {
                if line.hasPrefix("diff ") { inHunk = false }
                return Line(kind: .header, text: line, old: nil, new: nil)
            }
            if line.hasPrefix("+") {
                defer { new += 1 }
                return Line(kind: .added, text: line, old: nil, new: new)
            }
            if line.hasPrefix("-") {
                defer { old += 1 }
                return Line(kind: .removed, text: line, old: old, new: nil)
            }
            if line.hasPrefix("\\") { return Line(kind: .header, text: line, old: nil, new: nil) }
            defer {
                old += 1
                new += 1
            }
            return Line(kind: .context, text: line, old: old, new: new)
        }
    }

    var body: some View {
        let added = lines.filter { $0.kind == .added }.count
        let removed = lines.filter { $0.kind == .removed }.count
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 8) {
                Text("diff").font(PiDesign.Typeface.codeSmall).foregroundStyle(.secondary)
                Spacer()
                Text("+\(added)").foregroundStyle(PiDesign.Palette.success)
                Text("−\(removed)").foregroundStyle(PiDesign.Palette.danger)
            }
            .font(PiDesign.Typeface.codeSmall.weight(.semibold))
            .padding(.horizontal, 12)
            .padding(.vertical, 7)
            .background(PiDesign.Palette.sunken)
            Rectangle().fill(PiDesign.Palette.hairline).frame(height: 1)
            ScrollView(.horizontal, showsIndicators: false) {
                VStack(alignment: .leading, spacing: 0) {
                    ForEach(Array(lines.enumerated()), id: \.offset) { _, line in
                        row(line)
                    }
                }
                .padding(.vertical, 6)
            }
        }
        .font(PiDesign.Typeface.codeSmall)
        .clipShape(.rect(cornerRadius: PiDesign.Radius.control, style: .continuous))
        .piSurface(.flat, radius: PiDesign.Radius.control)
        .accessibilityIdentifier("diff")
    }

    private func row(_ line: Line) -> some View {
        HStack(spacing: 0) {
            Text(line.old.map(String.init) ?? "").frame(width: 30, alignment: .trailing)
            Text(line.new.map(String.init) ?? "").frame(width: 30, alignment: .trailing)
            Text(line.text.isEmpty ? " " : line.text)
                .foregroundStyle(foreground(line.kind))
                .padding(.leading, 10)
                .padding(.trailing, 12)
                .fixedSize()
        }
        .foregroundStyle(.tertiary)
        .padding(.vertical, 1)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(background(line.kind))
        .textSelection(.enabled)
    }

    private func foreground(_ kind: Line.Kind) -> Color {
        switch kind {
        case .header: .secondary
        case .hunk: PiDesign.Palette.accent
        case .added, .removed, .context: .primary
        }
    }

    private func background(_ kind: Line.Kind) -> Color {
        switch kind {
        case .added: PiDesign.Palette.added
        case .removed: PiDesign.Palette.removed
        default: .clear
        }
    }
}

// MARK: - Tables

/// Rows and columns: a header on a sunken band, hairlines between rows, tabular numbers, scrolling sideways when wide.
/// Markdown tables and JSON records (`RecordsTable`) both draw with it.
struct PiTable: View {
    let header: [AttributedString]
    let rows: [[AttributedString]]
    var alignments: [HorizontalAlignment] = []
    /// The header row's height, for the band behind it (a GridRow takes no background of its own).
    @State private var headerHeight: CGFloat = 0

    var body: some View {
        // A table that fits fills its card (the trailing spacer column takes the rest, so the band and lines reach the
        // edge); a wider one scrolls sideways.
        ViewThatFits(in: .horizontal) {
            grid
            ScrollView(.horizontal, showsIndicators: false) { grid }
        }
        .piSurface(.flat, radius: PiDesign.Radius.control)
        .clipShape(.rect(cornerRadius: PiDesign.Radius.control, style: .continuous))
    }

    private var grid: some View {
        Grid(alignment: .leading, horizontalSpacing: 18, verticalSpacing: 0) {
            GridRow {
                ForEach(Array(header.enumerated()), id: \.offset) { column, cell in
                    Text(cell)
                        .font(PiDesign.Typeface.cell.weight(.semibold))
                        .foregroundStyle(.secondary)
                        .gridColumnAlignment(column < alignments.count ? alignments[column] : .leading)
                        .padding(.vertical, 8)
                        .onGeometryChange(for: CGFloat.self, of: \.size.height) { height in
                            headerHeight = max(headerHeight, height)
                        }
                }
                Spacer(minLength: 0)
            }
            ForEach(Array(rows.enumerated()), id: \.offset) { _, row in
                Rectangle().fill(PiDesign.Palette.hairline).frame(height: 1).gridCellUnsizedAxes(.horizontal)
                GridRow {
                    ForEach(Array(row.enumerated()), id: \.offset) { _, cell in
                        Text(cell).font(PiDesign.Typeface.cell).padding(.vertical, 8)
                    }
                    Spacer(minLength: 0)
                }
            }
        }
        .padding(.horizontal, 12)
        .background(alignment: .top) {
            PiDesign.Palette.sunken.frame(height: headerHeight)
        }
    }
}

/// A tool's JSON output as a table, when it is a list of flat records (or an object holding one such list): up to
/// eight columns, in the order keys first appear.
struct RecordsTable: View {
    let columns: [String]
    let rows: [[String]]
    /// The records past `maxRows`, not drawn.
    let more: Int

    static let maxRows = 50

    init?(json text: String) {
        guard text.first == "[" || text.first == "{", let value = try? JSONSerialization.jsonObject(with: Data(text.utf8)) else { return nil }
        var list = value as? [Any]
        if list == nil, let object = value as? [String: Any] {
            let lists = object.values.compactMap { $0 as? [Any] }.filter { ($0.first as? [String: Any]) != nil }
            if lists.count == 1 { list = lists[0] }
        }
        guard let records = list?.compactMap({ $0 as? [String: Any] }), records.count >= 2, records.count == list?.count else { return nil }
        // JSONSerialization drops key order; the order keys first appear in the text is the tool's.
        func position(_ key: String) -> Int {
            text.range(of: "\"\(key)\"")?.lowerBound.utf16Offset(in: text) ?? .max
        }
        var columns: [String] = []
        for record in records {
            for key in record.keys.sorted(by: { position($0) < position($1) }) where !columns.contains(key) {
                // Only scalar values make a table; a nested value keeps the raw output.
                if let value = record[key], value is [Any] || value is [String: Any] { return nil }
                columns.append(key)
            }
        }
        guard !columns.isEmpty, columns.count <= 8 else { return nil }
        self.columns = columns
        rows = records.prefix(Self.maxRows).map { record in columns.map { Self.cell(record[$0]) } }
        more = max(0, records.count - Self.maxRows)
    }

    init(columns: [String], rows: [[String]]) {
        self.columns = columns
        self.rows = rows
        more = 0
    }

    private static func cell(_ value: Any?) -> String {
        switch value {
        case nil, is NSNull: return "—"
        case let number as NSNumber:
            // JSONSerialization's booleans are NSNumbers too; only CFBoolean ones read as Yes and No.
            if CFGetTypeID(number) == CFBooleanGetTypeID() { return number.boolValue ? "Yes" : "No" }
            return number.stringValue
        case let string as String: return string.count > 80 ? String(string.prefix(79)) + "…" : string
        default: return "\(value!)"
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            PiTable(
                header: columns.map { AttributedString(ApprovalDetails.label($0)) },
                rows: rows.map { $0.map { AttributedString($0) } }
            )
            if more > 0 {
                Text("\(more) more").font(.caption).foregroundStyle(.secondary)
            }
        }
        .accessibilityIdentifier("records.table")
    }
}

// MARK: - Tool output

/// A tool's text output in its card: a diff as a diff, records as a table (with the JSON a tap away), anything else as
/// monospaced text.
struct ToolOutputView: View {
    let output: String
    let isError: Bool
    @State private var raw = false

    var body: some View {
        if !isError, DiffView.looksLikeDiff(output) {
            DiffView(output)
        } else if !isError, !raw, let table = RecordsTable(json: output.trimmingCharacters(in: .whitespacesAndNewlines)) {
            VStack(alignment: .leading, spacing: 6) {
                table
                Button("Show JSON", systemImage: "curlybraces") { withAnimation(PiDesign.Motion.disclose) { raw = true } }
                    .font(.caption)
                    .buttonStyle(.plain)
                    .foregroundStyle(.secondary)
            }
        } else {
            Text(output)
                .font(PiDesign.Typeface.codeSmall)
                .foregroundStyle(isError ? PiDesign.Palette.danger : .primary)
                .textSelection(.enabled)
                .lineLimit(40)
                .frame(maxWidth: .infinity, alignment: .leading)
        }
    }
}

// MARK: - Gauge

/// A thin capsule filled to `value` (0…1), turning orange past 80% and red past 95%: how full a context is.
struct PiMeter: View {
    let value: Double

    var body: some View {
        let clamped = min(max(value, 0), 1)
        Capsule()
            .fill(PiDesign.Palette.sunken)
            .overlay(alignment: .leading) {
                GeometryReader { geometry in
                    Capsule().fill(tint).frame(width: max(geometry.size.width * clamped, clamped > 0 ? 3 : 0))
                }
            }
            .overlay { Capsule().strokeBorder(PiDesign.Palette.hairline, lineWidth: 0.5) }
            .frame(height: 4)
            .accessibilityHidden(true)
    }

    private var tint: Color {
        value > 0.95 ? PiDesign.Palette.danger : value > 0.8 ? PiDesign.Palette.warning : PiDesign.Palette.accent.opacity(0.7)
    }
}

struct ResultCard: View {
    let content: ResultCardContent
    let store: ChatStore

    var body: some View {
        switch content {
        case let .reminders(title, rows, truncated):
            RemindersCard(title: title, rows: rows, truncated: truncated, store: store)
        case let .events(title, rows, days):
            EventsCard(title: title, rows: rows, days: days, store: store)
        case let .location(value):
            LocationCard(value: value)
        case let .health(value):
            HealthCard(value: value)
        case let .web(value):
            WebSearchCard(value: value)
        case let .photos(value):
            PhotosCard(value: value)
        case let .weather(value):
            WeatherCard(value: value)
        case let .musicSearch(value):
            MusicSearchCard(value: value)
        case let .musicPlayback(value):
            MusicPlaybackCard(value: value)
        }
    }
}

// MARK: Shell

/// The frame every card shares: where it came from, a title, Share, and Expand when the content is cut short in the
/// chat. `content(true)` is the expanded sheet's.
struct ResultCardShell<Content: View>: View {
    let source: String
    let symbol: String
    let tint: Color
    let title: String
    var subtitle: String?
    let share: String
    var expandable = false
    @ViewBuilder let content: (_ expanded: Bool) -> Content
    @State private var expanded = false

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            header
            content(false)
        }
        .padding(PiDesign.Space.l)
        .frame(maxWidth: .infinity, alignment: .leading)
        .piSurface(.card, radius: PiDesign.Radius.card)
        .sheet(isPresented: $expanded) {
            NavigationStack {
                ScrollView {
                    VStack(alignment: .leading, spacing: 12) {
                        header
                        content(true)
                    }
                    .padding()
                }
                .toolbar {
                    ToolbarItem(placement: .confirmationAction) { Button("Done") { expanded = false } }
                }
            }
            .presentationDetents([.medium, .large])
        }
    }

    private var header: some View {
        HStack(alignment: .top, spacing: 8) {
            VStack(alignment: .leading, spacing: 3) {
                Label(source.uppercased(), systemImage: symbol)
                    .piKicker(tint)
                Text(title).font(.title3.weight(.semibold))
                if let subtitle {
                    Text(subtitle).font(.subheadline).foregroundStyle(.secondary)
                }
            }
            Spacer(minLength: 0)
            if !expanded {
                ShareLink(item: share) {
                    Image(systemName: "square.and.arrow.up").frame(width: 20, height: 20)
                }
                .buttonStyle(.glass)
                .buttonBorderShape(.circle)
                .accessibilityLabel("Share")
                if expandable {
                    Button {
                        expanded = true
                    } label: {
                        Image(systemName: "arrow.up.left.and.arrow.down.right").frame(width: 20, height: 20)
                    }
                    .buttonStyle(.glass)
                    .buttonBorderShape(.circle)
                    .accessibilityLabel("Expand")
                }
            }
        }
        .controlSize(.small)
    }
}

struct RemindersCard: View {
    let title: String
    let rows: [ReminderRow]
    let truncated: Bool
    let store: ChatStore
    private let shown = 6

    var body: some View {
        ResultCardShell(
            source: "Reminders",
            symbol: "checklist",
            tint: .orange,
            title: title,
            subtitle: rows.count < 2 ? nil : "\(rows.count)\(truncated ? "+" : "") reminders",
            share: rows.map { "• \($0.title)\(due($0).map { " (\($0))" } ?? "")" }.joined(separator: "\n"),
            expandable: rows.count > shown
        ) { expanded in
            let visible = expanded ? rows : Array(rows.prefix(shown))
            VStack(alignment: .leading, spacing: 10) {
                ForEach(groups(visible), id: \.list) { group in
                    VStack(alignment: .leading, spacing: 8) {
                        if showsLists {
                            Text(group.list.uppercased())
                                .font(.caption.weight(.bold))
                                .tracking(1)
                                .foregroundStyle(color(group.list))
                        }
                        ForEach(Array(group.rows.enumerated()), id: \.offset) { _, row in
                            reminder(row)
                        }
                    }
                }
                if rows.isEmpty {
                    Text("No reminders.").foregroundStyle(.secondary)
                } else if !expanded, rows.count > shown {
                    Text("\(rows.count - shown) more").font(.footnote).foregroundStyle(.secondary)
                }
            }
        }
        .onAppear {
            store.loadListColors()
            store.loadReminderStates(rows.compactMap(\.id))
        }
    }

    /// List names head their rows unless there is one list and the title names it.
    private var showsLists: Bool { Set(rows.map { $0.list ?? "" }).count > 1 || !title.contains(rows.first?.list ?? "") }

    private func groups(_ rows: [ReminderRow]) -> [(list: String, rows: [ReminderRow])] {
        var order: [String] = []
        var byList: [String: [ReminderRow]] = [:]
        for row in rows {
            let list = row.list ?? ""
            if byList[list] == nil { order.append(list) }
            byList[list, default: []].append(row)
        }
        return order.map { ($0, byList[$0]!) }
    }

    private func color(_ list: String) -> Color { store.listColors?.reminders[list].map { Color(uiColor: $0) } ?? .orange }

    private func done(_ row: ReminderRow) -> Bool { row.id.flatMap { store.reminderDone[$0] } ?? row.completed ?? false }

    private func toggle(_ row: ReminderRow, done: Bool) {
        guard let id = row.id else { return }
        Task { await store.setReminder(id, done: !done) }
    }

    @ViewBuilder private func reminder(_ row: ReminderRow) -> some View {
        let done = done(row)
        let overdue = !done && (row.due.flatMap(ISODate.date).map { $0 < .now } ?? false)
        HStack(alignment: .firstTextBaseline, spacing: 12) {
            Button {
                toggle(row, done: done)
            } label: {
                Image(systemName: done ? "checkmark.circle.fill" : "circle")
                    .font(.title3)
                    .foregroundStyle(done ? color(row.list ?? "") : .secondary)
                    .contentTransition(.symbolEffect(.replace))
            }
            .buttonStyle(.plain)
            .disabled(row.id == nil)
            .accessibilityLabel(done ? "Mark not done" : "Mark done")
            VStack(alignment: .leading, spacing: 2) {
                Text("\(priorityMarks(row.priority))\(row.title)")
                    .strikethrough(done)
                    .foregroundStyle(done ? .secondary : .primary)
                if let due = due(row) {
                    Text(due).font(.subheadline).foregroundStyle(overdue ? .red : .secondary)
                }
            }
            Spacer(minLength: 0)
        }
        .contentShape(.rect)
        .contextMenu {
            if row.id != nil {
                Button(done ? "Mark not done" : "Mark done", systemImage: done ? "circle" : "checkmark.circle") { toggle(row, done: done) }
            }
            Button("Copy", systemImage: "doc.on.doc") { UIPasteboard.general.string = row.title }
        }
        .animation(.snappy, value: done)
    }

    private func priorityMarks(_ priority: Int?) -> Text {
        guard let priority, priority > 0 else { return Text("") }
        let marks = priority < 5 ? "!!! " : priority == 5 ? "!! " : "! "
        return Text(marks).foregroundStyle(.orange).bold()
    }

    private func due(_ row: ReminderRow) -> String? { row.due.flatMap(ISODate.date).map { ISODate.relative($0) } }
}

struct EventsCard: View {
    let title: String
    let rows: [EventRow]
    /// The range spans days: rows are grouped under each day.
    let days: Bool
    let store: ChatStore
    private let shown = 6

    var body: some View {
        ResultCardShell(
            source: "Calendar",
            symbol: "calendar",
            tint: .red,
            title: title,
            subtitle: rows.count < 2 ? nil : "\(rows.count) events",
            share: rows.map { "• \($0.title), \(time($0))" }.joined(separator: "\n"),
            expandable: rows.count > shown
        ) { expanded in
            let visible = expanded ? rows : Array(rows.prefix(shown))
            VStack(alignment: .leading, spacing: 10) {
                ForEach(Array(visible.enumerated()), id: \.offset) { index, row in
                    if days, let day = day(row), index == 0 || self.day(visible[index - 1]) != day {
                        Text(day.uppercased()).font(.caption.weight(.bold)).tracking(1).foregroundStyle(.secondary).padding(.top, index == 0 ? 0 : 4)
                    }
                    event(row)
                }
                if rows.isEmpty {
                    Text("No events.").foregroundStyle(.secondary)
                } else if !expanded, rows.count > shown {
                    Text("\(rows.count - shown) more").font(.footnote).foregroundStyle(.secondary)
                }
            }
        }
        .onAppear { store.loadListColors() }
    }

    private func event(_ row: EventRow) -> some View {
        HStack(spacing: 10) {
            RoundedRectangle(cornerRadius: 2)
                .fill(store.listColors?.calendars[row.calendar ?? ""].map { Color(uiColor: $0) } ?? .red)
                .frame(width: 4)
            VStack(alignment: .leading, spacing: 2) {
                Text(row.title).font(.body.weight(.medium))
                Text([time(row), row.location].compactMap(\.self).joined(separator: " · "))
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    .lineLimit(2)
            }
            Spacer(minLength: 0)
        }
        .fixedSize(horizontal: false, vertical: true)
    }

    private func day(_ row: EventRow) -> String? {
        ISODate.date(row.start).map { Calendar.current.isDateInToday($0) ? "Today" : $0.formatted(.dateTime.weekday(.abbreviated).month(.abbreviated).day()) }
    }

    private func time(_ row: EventRow) -> String {
        if row.allDay == true { return "All day" }
        guard let start = ISODate.date(row.start) else { return row.start }
        let startText = days || title.contains("Added") ? ISODate.relative(start) : start.formatted(date: .omitted, time: .shortened)
        guard let end = ISODate.date(row.end), end > start else { return startText }
        return "\(startText) – \(end.formatted(date: .omitted, time: .shortened))"
    }
}

struct LocationCard: View {
    let value: LocationResult
    @Environment(\.openURL) private var openURL

    var body: some View {
        ResultCardShell(
            source: "Location",
            symbol: "location.fill",
            tint: .blue,
            title: value.place?.name ?? value.place?.city ?? "Current location",
            subtitle: value.place?.name == nil ? nil : value.place?.city,
            share: [value.place?.address, value.mapsURL?.absoluteString].compactMap(\.self).joined(separator: "\n")
        ) { expanded in
            VStack(alignment: .leading, spacing: 10) {
                Map(
                    initialPosition: .region(.init(center: value.coordinate, latitudinalMeters: max((value.accuracyMeters ?? 100) * 6, 600), longitudinalMeters: max((value.accuracyMeters ?? 100) * 6, 600))),
                    interactionModes: expanded ? .all : []
                ) {
                    Marker(value.place?.name ?? "Here", coordinate: value.coordinate)
                }
                .frame(height: expanded ? 360 : 170)
                .clipShape(.rect(cornerRadius: PiDesign.Radius.control + 2, style: .continuous))
                if let address = value.place?.address {
                    Label(address, systemImage: "mappin.and.ellipse").font(.subheadline)
                }
                if let url = value.mapsURL {
                    Button("Open in Maps", systemImage: "map") { openURL(url) }
                        .buttonStyle(.glassProminent)
                        .controlSize(.small)
                }
            }
        }
    }
}

struct HealthCard: View {
    let value: HealthResult

    var body: some View {
        let total = value.total
        ResultCardShell(
            source: "Health",
            symbol: "heart.fill",
            tint: .pink,
            title: value.name,
            subtitle: subtitle,
            share: "\(value.name): \(total.map(value.format) ?? "no data")"
        ) { expanded in
            VStack(alignment: .leading, spacing: 10) {
                if let total, value.note == nil {
                    Text(value.format(total)).font(.system(size: 40, weight: .semibold, design: .rounded)).contentTransition(.numericText())
                }
                if let note = value.note {
                    Text(note).font(.subheadline).foregroundStyle(.secondary)
                } else if value.buckets.count > 1 {
                    Chart(Array(value.buckets.enumerated()), id: \.offset) { _, bucket in
                        if let date = bucket.date, let y = bucket.value {
                            BarMark(x: .value("Time", date, unit: value.interval == "hour" ? .hour : .day), y: .value(value.name, y))
                                .foregroundStyle(.pink.gradient)
                                .cornerRadius(3)
                        }
                    }
                    .chartYAxis { AxisMarks(position: .leading) }
                    .frame(height: expanded ? 260 : 130)
                }
            }
        }
    }

    private var subtitle: String? {
        let dates = value.buckets.compactMap(\.date)
        guard let first = dates.first else { return nil }
        let summed = value.buckets.contains { $0.sum != nil || $0.hoursAsleep != nil }
        let range = dates.count > 1 && value.interval == "day"
            ? "\(first.formatted(.dateTime.month(.abbreviated).day())) – \(dates.last!.formatted(.dateTime.month(.abbreviated).day()))"
            : Calendar.current.isDateInToday(first) ? "Today" : first.formatted(.dateTime.weekday(.wide).month(.abbreviated).day())
        return summed ? range : "\(range) · average"
    }
}

struct WebSearchCard: View {
    let value: WebSearchResult
    @Environment(\.openURL) private var openURL
    private static let collapsed = 4

    var body: some View {
        ResultCardShell(
            source: "Web",
            symbol: "globe",
            tint: .teal,
            title: value.query,
            subtitle: [value.results.count == 1 ? "1 result" : "\(value.results.count) results", value.provider].compactMap(\.self).joined(separator: " · "),
            share: value.results.map { "\($0.title)\n\($0.url)" }.joined(separator: "\n\n"),
            expandable: value.results.count > Self.collapsed
        ) { expanded in
            VStack(alignment: .leading, spacing: 12) {
                ForEach(expanded ? value.results : Array(value.results.prefix(Self.collapsed)), id: \.self) { row in
                    Button {
                        if let url = URL(string: row.url) { openURL(url) }
                    } label: {
                        result(row, expanded: expanded)
                    }
                    .buttonStyle(.plain)
                }
            }
        }
    }

    private func result(_ row: WebSearchResult.Row, expanded: Bool) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(source(row)).font(.caption).foregroundStyle(.secondary).lineLimit(1)
            Text(row.title.isEmpty ? row.url : row.title)
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(.tint)
                .lineLimit(2)
                .multilineTextAlignment(.leading)
            if expanded, let snippet = row.snippet, !snippet.isEmpty {
                Text(snippet).font(.caption).foregroundStyle(.secondary).lineLimit(4)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .contentShape(.rect)
    }

    /// "Earendil · Jun 1, 2026": the site, or the link's host, and the date when it parses.
    private func source(_ row: WebSearchResult.Row) -> String {
        let site = row.site ?? URL(string: row.url)?.host()
        let date = row.date.flatMap(ISODate.date)?.formatted(.dateTime.month(.abbreviated).day().year())
        return [site, date].compactMap(\.self).joined(separator: " · ")
    }
}

struct WeatherCard: View {
    let value: WeatherResult
    private let shownDays = 5
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.openURL) private var openURL

    var body: some View {
        // Redrawn each minute, so "Now" and "Today" move on while the card stays on screen.
        TimelineView(.everyMinute) { _ in card }
    }

    private var card: some View {
        ResultCardShell(
            source: "Weather",
            symbol: "cloud.sun.fill",
            tint: .cyan,
            title: value.title,
            subtitle: subtitle,
            share: share,
            expandable: (value.daily?.count ?? 0) > shownDays
        ) { expanded in
            VStack(alignment: .leading, spacing: 14) {
                if let current = value.current { now(current) }
                ForEach(value.alerts ?? [], id: \.self) { alert($0) }
                if let hours = value.hourly, !hours.isEmpty { hourly(hours) }
                if let days = value.daily, !days.isEmpty { daily(expanded ? days : Array(days.prefix(shownDays))) }
                attribution
            }
        }
    }

    private var subtitle: String? {
        let place = value.place?.name == nil ? nil : value.place?.city
        let day = value.today ?? value.daily?.first
        let range = day.map { "H \(value.degrees($0.high))  L \(value.degrees($0.low))" }
        let parts = [place, value.current == nil ? nil : range].compactMap(\.self)
        return parts.isEmpty ? nil : parts.joined(separator: " · ")
    }

    private var share: String {
        var lines = ["Weather in \(value.title)"]
        if let current = value.current { lines.append("\(value.degrees(current.temperature))\(value.units.temperature.dropFirst()), \(current.condition)") }
        for hour in value.hourly ?? [] {
            let chance = chance(hour.precipitationChance).map { ", \($0) rain" } ?? ""
            lines.append("\(hourName(hour.at)): \(value.degrees(hour.temperature))\(chance)")
        }
        for day in value.daily ?? [] {
            lines.append("\(dayName(day.date)): \(day.condition), \(value.degrees(day.high)) / \(value.degrees(day.low))")
        }
        // The attribution travels with the data (WeatherKit's terms).
        lines.append("\nData: \(value.attribution?.service ?? "Apple Weather") · \(legalURL.absoluteString)")
        return lines.joined(separator: "\n")
    }

    // MARK: Now

    private func now(_ current: WeatherResult.Current) -> some View {
        HStack(alignment: .center, spacing: 14) {
            Image(systemName: current.symbol)
                .symbolRenderingMode(.multicolor)
                .font(.system(size: 44))
                .frame(width: 56)
            VStack(alignment: .leading, spacing: 2) {
                Text(value.degrees(current.temperature))
                    .font(.system(size: 44, weight: .semibold, design: .rounded))
                    .contentTransition(.numericText())
                Text(current.condition).font(.subheadline.weight(.medium))
                if let feelsLike = current.feelsLike, feelsLike != current.temperature {
                    Text("Feels like \(value.degrees(feelsLike))").font(.subheadline).foregroundStyle(.secondary)
                }
            }
            Spacer(minLength: 0)
            VStack(alignment: .leading, spacing: 6) {
                if let wind = current.wind {
                    stat("wind", "\(wind.speed) \(value.units.speed)\(wind.direction.map { " \($0)" } ?? "")")
                }
                if let humidity = current.humidity { stat("humidity.fill", "\(humidity)%") }
                if let uv = current.uvIndex { stat("sun.max.fill", "UV \(uv)") }
            }
            .font(.footnote)
            .foregroundStyle(.secondary)
        }
    }

    private func stat(_ symbol: String, _ text: String) -> some View {
        Label(text, systemImage: symbol).labelStyle(.titleAndIcon).monospacedDigit()
    }

    /// An alert opens its details when it has a link; one without stays at full strength instead of a dimmed button.
    @ViewBuilder private func alert(_ alert: WeatherResult.Alert) -> some View {
        if let url = alert.url.flatMap(URL.init(string:)) {
            Button { openURL(url) } label: { alertBody(alert) }.buttonStyle(.plain)
        } else {
            alertBody(alert)
        }
    }

    private func alertBody(_ alert: WeatherResult.Alert) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(PiDesign.Palette.warning)
            VStack(alignment: .leading, spacing: 2) {
                Text(alert.summary).font(.subheadline.weight(.semibold)).foregroundStyle(.primary)
                if let source = alert.source { Text(source).font(.caption).foregroundStyle(.secondary) }
            }
            Spacer(minLength: 0)
        }
        .padding(PiDesign.Space.m)
        .background(PiDesign.Palette.warning.opacity(0.12), in: .rect(cornerRadius: PiDesign.Radius.control, style: .continuous))
    }

    // MARK: Hours

    private func hourly(_ hours: [WeatherResult.Hour]) -> some View {
        ScrollView(.horizontal) {
            HStack(spacing: 18) {
                ForEach(hours, id: \.self) { hour in
                    VStack(spacing: 6) {
                        Text(hourLabel(hour.at))
                            .font(.caption.weight(.medium))
                            .foregroundStyle(.secondary)
                        Image(systemName: hour.symbol)
                            .symbolRenderingMode(.multicolor)
                            .font(.title3)
                            .frame(height: 26)
                        Text(chance(hour.precipitationChance) ?? " ")
                            .font(.caption2.weight(.semibold))
                            .foregroundStyle(.cyan)
                        Text(value.degrees(hour.temperature)).font(.subheadline.weight(.semibold)).monospacedDigit()
                    }
                    .accessibilityElement(children: .combine)
                }
            }
            .padding(.vertical, 2)
        }
        .scrollIndicators(.hidden)
    }

    // MARK: Days

    private func daily(_ days: [WeatherResult.Day]) -> some View {
        let lowest = days.map(\.low).min() ?? 0
        let highest = days.map(\.high).max() ?? 0
        return VStack(spacing: 10) {
            ForEach(days, id: \.self) { day in
                HStack(spacing: 10) {
                    Text(dayName(day.date))
                        .font(.subheadline.weight(.medium))
                        .frame(width: 52, alignment: .leading)
                    Image(systemName: day.symbol)
                        .symbolRenderingMode(.multicolor)
                        .frame(width: 26)
                    Text(chance(day.precipitationChance) ?? "")
                        .font(.caption2.weight(.semibold))
                        .foregroundStyle(.cyan)
                        .frame(width: 32, alignment: .leading)
                    Text(value.degrees(day.low))
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                        .monospacedDigit()
                        .frame(width: 36, alignment: .trailing)
                    TemperatureRange(low: day.low, high: day.high, lowest: lowest, highest: highest)
                        .frame(height: 5)
                    Text(value.degrees(day.high))
                        .font(.subheadline.weight(.semibold))
                        .monospacedDigit()
                        .frame(width: 36, alignment: .trailing)
                }
                .accessibilityElement(children: .ignore)
                .accessibilityLabel("\(dayName(day.date)): \(day.condition), high \(day.high)°, low \(day.low)°")
            }
        }
    }

    /// A chance of rain worth showing: 20% and up, rounded to tens as the Weather app does.
    private func chance(_ percent: Int?) -> String? {
        guard let percent, percent >= 20 else { return nil }
        return "\(Int((Double(percent) / 10).rounded()) * 10)%"
    }

    /// "Now" only for the hour in progress, so a forecast read later shows its hours by time.
    private func hourLabel(_ text: String) -> String {
        if let start = ISODate.date(text), start <= .now, Date.now < start.addingTimeInterval(3600) { return "Now" }
        return hourName(text)
    }

    private func hourName(_ text: String) -> String {
        guard let date = ISODate.date(text) else { return "" }
        var style = Date.FormatStyle.dateTime.hour()
        style.timeZone = value.zone
        return date.formatted(style)
    }

    private func dayName(_ text: String) -> String {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = value.zone
        let parts = text.split(separator: "-").compactMap { Int($0) }
        guard parts.count == 3,
              let date = calendar.date(from: DateComponents(year: parts[0], month: parts[1], day: parts[2]))
        else { return text }
        if calendar.isDateInToday(date) { return "Today" }
        var style = Date.FormatStyle.dateTime.weekday(.abbreviated)
        style.timeZone = value.zone
        return date.formatted(style)
    }

    // MARK: Attribution

    private var legalURL: URL {
        value.attribution.flatMap { URL(string: $0.legalURL) } ?? URL(string: "https://weatherkit.apple.com/legal-attribution.html")!
    }

    /// Apple Weather's mark and its data sources' page, as WeatherKit's terms require.
    private var attribution: some View {
        let logo = (colorScheme == .dark ? value.attribution?.logoDark : value.attribution?.logoLight).flatMap(URL.init(string:))
        return HStack(spacing: 8) {
            AsyncImage(url: logo) { phase in
                if let image = phase.image {
                    image.resizable().scaledToFit()
                } else {
                    Text("\u{F8FF} Weather").font(.caption.weight(.semibold))
                }
            }
            .frame(height: 12)
            .accessibilityLabel(value.attribution?.service ?? "Apple Weather")
            Spacer(minLength: 0)
            Button("Data sources") { openURL(legalURL) }
                .font(.caption)
                .buttonStyle(.plain)
                .foregroundStyle(.secondary)
                .underline()
        }
        .foregroundStyle(.secondary)
    }
}

/// A day's low-to-high bar on the scale of the days shown, cool to warm.
private struct TemperatureRange: View {
    let low: Int
    let high: Int
    let lowest: Int
    let highest: Int

    var body: some View {
        GeometryReader { proxy in
            let span = Double(max(highest - lowest, 1))
            let start = Double(low - lowest) / span * proxy.size.width
            let width = max(Double(high - low) / span * proxy.size.width, proxy.size.height)
            ZStack(alignment: .leading) {
                Capsule().fill(PiDesign.Palette.hairlineStrong)
                Capsule()
                    .fill(LinearGradient(colors: [.cyan, .green, .yellow, .orange], startPoint: .leading, endPoint: .trailing))
                    .frame(width: width)
                    .offset(x: min(start, proxy.size.width - width))
            }
        }
    }
}

struct MusicSearchCard: View {
    let value: MusicSearchResult
    private static let shown = 3

    var body: some View {
        let sections = value.sections
        ResultCardShell(
            source: value.source == "library" ? "Music Library" : "Apple Music",
            symbol: "music.note",
            tint: .pink,
            title: "\u{201C}\(value.query)\u{201D}",
            subtitle: value.count == 1 ? "1 match" : "\(value.count) matches",
            share: sections.flatMap(\.items).map { [$0.title, $0.subtitle, $0.url].compactMap(\.self).joined(separator: " – ") }.joined(separator: "\n"),
            expandable: sections.contains { $0.items.count > Self.shown }
        ) { expanded in
            VStack(alignment: .leading, spacing: 12) {
                if sections.isEmpty {
                    Text("No matches.").font(.subheadline).foregroundStyle(.secondary)
                }
                ForEach(sections, id: \.title) { section in
                    VStack(alignment: .leading, spacing: 8) {
                        if sections.count > 1 { Text(section.title.uppercased()).piKicker() }
                        ForEach(expanded ? section.items : Array(section.items.prefix(Self.shown))) { item in
                            MusicItemRow(item: item)
                        }
                    }
                }
                if let note = value.note {
                    Text(note).font(.caption).foregroundStyle(.secondary)
                }
            }
        }
    }
}

/// A match; a tap opens it in the Music app (never the in-app browser, which cannot play it).
struct MusicItemRow: View {
    let item: MusicItem

    var body: some View {
        Button {
            if let url = item.url.flatMap(URL.init(string:)) { UIApplication.shared.open(url) }
        } label: {
            HStack(spacing: 10) {
                MusicArtwork(url: item.artwork, symbol: item.symbol, round: item.kind == "artist", size: 44)
                VStack(alignment: .leading, spacing: 2) {
                    Text(item.title).font(.subheadline.weight(.medium)).lineLimit(1)
                    if let subtitle = item.subtitle {
                        Text(subtitle).font(.caption).foregroundStyle(.secondary).lineLimit(1)
                    }
                }
                Spacer(minLength: 0)
                if let seconds = item.seconds {
                    Text(Duration.seconds(seconds).formatted(.time(pattern: .minuteSecond)))
                        .font(.caption.monospacedDigit()).foregroundStyle(.secondary)
                }
            }
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .disabled(item.url == nil)
    }
}

struct MusicPlaybackCard: View {
    let value: MusicPlaybackResult

    var body: some View {
        let now = value.nowPlaying
        let title = now.title ?? value.playing?.title ?? "Nothing playing"
        ResultCardShell(
            source: "Music",
            symbol: "play.circle.fill",
            tint: .pink,
            title: Self.status(now.status),
            share: [title, now.artist].compactMap(\.self).joined(separator: " – ")
        ) { _ in
            HStack(spacing: 12) {
                MusicArtwork(url: now.artwork ?? value.playing?.artwork, symbol: value.playing?.symbol ?? "music.note", round: false, size: 56)
                VStack(alignment: .leading, spacing: 2) {
                    Text(title).font(.headline).lineLimit(2)
                    if let line = [now.artist, now.album].compactMap(\.self).filter({ !$0.isEmpty }).joined(separator: " · ").nilIfEmpty {
                        Text(line).font(.subheadline).foregroundStyle(.secondary).lineLimit(1)
                    }
                    if let playing = value.playing, playing.kind != "song" {
                        Label("From \(playing.title)", systemImage: playing.symbol).font(.caption).foregroundStyle(.secondary).lineLimit(1)
                    }
                }
                Spacer(minLength: 0)
                if now.shuffle == true {
                    Image(systemName: "shuffle").font(.caption).foregroundStyle(.secondary).accessibilityLabel("Shuffle")
                }
            }
        }
    }

    private static func status(_ status: String) -> String {
        switch status {
        case "playing": "Playing"
        case "paused": "Paused"
        case "stopped": "Stopped"
        case "interrupted": "Interrupted"
        default: "Now playing"
        }
    }
}

/// Catalog artwork from Apple Music's image URL; a tile with the kind's symbol while it loads or when there is none.
struct MusicArtwork: View {
    let url: String?
    let symbol: String
    let round: Bool
    let size: CGFloat

    var body: some View {
        let placeholder = ZStack {
            Color(.tertiarySystemFill)
            Image(systemName: symbol).font(.system(size: size * 0.36)).foregroundStyle(.secondary)
        }
        Group {
            if let url = url.flatMap(URL.init(string:)) {
                AsyncImage(url: url) { phase in
                    if let image = phase.image { image.resizable().scaledToFill() } else { placeholder }
                }
            } else {
                placeholder
            }
        }
        .frame(width: size, height: size)
        .clipShape(round ? AnyShape(.circle) : AnyShape(.rect(cornerRadius: PiDesign.Radius.chip, style: .continuous)))
        .accessibilityHidden(true)
    }
}

private extension String {
    var nilIfEmpty: String? { isEmpty ? nil : self }
}

struct PhotosCard: View {
    let value: PhotosResult
    @State private var shown: PhotosResult.Match?

    var body: some View {
        ResultCardShell(
            source: "Photos",
            symbol: "photo.on.rectangle.angled",
            tint: .orange,
            title: "\u{201C}\(value.query)\u{201D}",
            subtitle: value.results.count == 1 ? "1 match" : "\(value.results.count) matches",
            share: value.query,
            expandable: value.results.count > 8
        ) { expanded in
            VStack(alignment: .leading, spacing: 8) {
                if value.results.isEmpty {
                    Text("No matching photos.").font(.subheadline).foregroundStyle(.secondary)
                } else {
                    LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 4), count: 4), spacing: 4) {
                        ForEach(expanded ? value.results : Array(value.results.prefix(8))) { match in
                            Button {
                                shown = match
                            } label: {
                                PhotoThumbnail(id: match.id)
                                    .overlay(alignment: .bottomTrailing) {
                                        if match.favorite == true {
                                            Image(systemName: "heart.fill").font(.caption2).foregroundStyle(.white).padding(4).shadow(radius: 2)
                                        }
                                    }
                            }
                            .buttonStyle(.plain)
                            .accessibilityLabel(match.date.flatMap(ISODate.date).map { "Photo from \($0.formatted(date: .abbreviated, time: .omitted))" } ?? "Photo")
                        }
                    }
                }
                if let note = value.note {
                    Text(note).font(.caption).foregroundStyle(.secondary)
                }
            }
        }
        .sheet(item: $shown) { match in
            PhotoViewer(match: match)
        }
    }
}

/// A square thumbnail from the library; a gray tile when the photo is gone or access was taken away.
struct PhotoThumbnail: View {
    let id: String
    @State private var image: UIImage?

    var body: some View {
        Color(.tertiarySystemFill)
            .aspectRatio(1, contentMode: .fit)
            .overlay {
                if let image {
                    Image(uiImage: image).resizable().scaledToFill()
                }
            }
            .clipShape(.rect(cornerRadius: 8))
            .task(id: id) { image = await PhotoLoader.image(id, size: CGSize(width: 240, height: 240), mode: .aspectFill) }
    }
}

struct PhotoViewer: View {
    let match: PhotosResult.Match
    @State private var image: UIImage?
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            Group {
                if let image {
                    Image(uiImage: image).resizable().scaledToFit()
                } else {
                    ProgressView()
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .navigationTitle(match.date.flatMap(ISODate.date)?.formatted(date: .abbreviated, time: .shortened) ?? "Photo")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } }
                if let image {
                    ToolbarItem(placement: .topBarLeading) {
                        ShareLink(item: Image(uiImage: image), preview: SharePreview("Photo", image: Image(uiImage: image)))
                    }
                }
            }
        }
        // The full view may fetch the original from iCloud; thumbnails never do.
        .task { image = await PhotoLoader.image(match.id, size: CGSize(width: 1400, height: 1400), mode: .aspectFit, network: true) }
    }
}
