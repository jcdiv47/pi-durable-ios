import Photos
import PiAppleTools
import UIKit

/// Settings › Photo Search: how much of the library the on-device index covers, and
/// indexing now, stopping, or deleting the index. Builds without the model in the app download it here
/// (`ClipModelDownload`).
final class PhotoSearchSettingsViewController: FormViewController {
    private var status: PhotoIndex.Status? { didSet { if status != oldValue { reload() } } }
    private var download: ClipModelDownload.State? { didSet { if download != oldValue { reload() } } }
    /// Built into the app by scripts/fetch-mobileclip.sh: nothing to download or remove.
    private let bundled = ClipModelFiles.bundled() != nil
    /// Refreshes the progress once a second while the page is open (PhotoIndex and the download aren't observable).
    private var polling: Task<Void, Never>?

    init() {
        super.init()
        title = "Photo Search"
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    override func viewWillAppear(_ animated: Bool) {
        super.viewWillAppear(animated)
        polling?.cancel()
        polling = Task { [weak self] in
            while !Task.isCancelled {
                await self?.refresh()
                try? await Task.sleep(for: .seconds(1))
            }
        }
    }

    override func viewDidDisappear(_ animated: Bool) {
        super.viewDidDisappear(animated)
        polling?.cancel()
        polling = nil
    }

    override func sections() -> [FormSection] {
        var sections: [FormSection] = []
        var rows: [FormRow] = []
        if let status {
            rows.append(.value("Model", model(status)))
            rows.append(.value("Photos Access", access))
            rows.append(.value("Indexed", status.total.map { "\(status.indexed.formatted()) of \($0.formatted())" } ?? status.indexed.formatted()))
            if let total = status.total, total > 0, status.indexed < total {
                rows.append(.settingsProgress(id: "progress", fraction: Double(status.indexed) / Double(total)))
            }
        } else {
            rows.append(.settingsProgress(id: "loading", fraction: nil))
        }
        sections.append(FormSection(id: "status", footer: "Ask Pi to find a photo by what it shows, like \u{201C}the whiteboard from Tuesday\u{201D}. Pi indexes your photos on this iPhone, while the app is open and overnight while it charges. Pi's model only gets the matches' dates; you see the photos.",
                                    rows: rows))

        if !bundled, let download {
            sections.append(modelSection(download))
        }

        if let status {
            var actions: [FormRow] = []
            if !status.authorized {
                actions.append(.button("Allow Photos Access") { [weak self] in
                    Task {
                        _ = await PHPhotoLibrary.requestAuthorization(for: .readWrite)
                        await PhotoIndex.shared.startIndexing()
                        await self?.refresh()
                    }
                })
            } else if status.running {
                actions.append(.button("Stop Indexing") { [weak self] in Task { await PhotoIndex.shared.stop(); await self?.refresh() } })
            } else {
                actions.append(FormRow.button("Index Now") { [weak self] in Task { await PhotoIndex.shared.startIndexing(); await self?.refresh() } }
                    .enabled(status.modelInstalled))
            }
            actions.append(FormRow.button("Delete Index", role: .destructive) { [weak self] in
                self?.confirmDestructive("Delete the photo index?", message: "Your photos stay as they are. Pi indexes them again the next time it searches.",
                                         button: "Delete Index") { [weak self] in
                    Task { try? await PhotoIndex.shared.deleteIndex(); await self?.refresh() }
                }
            }.enabled(status.indexed > 0))
            sections.append(FormSection(id: "actions", rows: actions))
        }
        return sections
    }

    private var access: String {
        switch PHPhotoLibrary.authorizationStatus(for: .readWrite) {
        case .authorized: "All Photos"
        case .limited: "Selected Photos"
        case .notDetermined: "Not asked yet"
        default: "Not allowed"
        }
    }

    private func modelSection(_ download: ClipModelDownload.State) -> FormSection {
        var rows: [FormRow] = []
        switch download {
        case .notDownloaded, .failed:
            rows.append(.button("Download Model (\(size(ClipModelDownload.totalBytes)))") { [weak self] in Task { await self?.install() } })
        case let .downloading(received, total), let .waitingForWiFi(received, total):
            rows.append(.settingsProgress(id: "download", fraction: total > 0 ? Double(received) / Double(total) : 0))
            rows.append(.button("Cancel Download") { Task { await ClipModelDownload.shared.cancel() } })
        case .installing:
            rows.append(.settingsProgress(id: "installing", fraction: nil))
        case .installed:
            rows.append(.button("Remove Model", role: .destructive) { [weak self] in
                self?.confirmDestructive("Remove the model?", message: "Photo search stops working until you download it again. The index is kept.",
                                         button: "Remove Model") { [weak self] in
                    Task {
                        await PhotoIndex.shared.unloadModel()
                        try? await ClipModelDownload.shared.remove()
                        await self?.refresh()
                    }
                }
            })
        }
        let footer: String = switch download {
        case let .failed(message):
            "The download stopped: \(message) Downloading again keeps what already arrived."
        case .installed:
            "MobileCLIP-S2 runs on this iPhone. Removing it frees \(size(ClipModelDownload.totalBytes))."
        default:
            "Photo search needs MobileCLIP-S2 from Hugging Face, downloaded once over Wi-Fi. It goes on while you use other apps; Pi installs it the next time it’s open."
        }
        return FormSection(id: "model", footer: .plain(footer), rows: rows)
    }

    private func model(_ status: PhotoIndex.Status) -> String {
        if bundled { return "MobileCLIP, in the app" }
        switch download {
        case .installed?: return status.modelInstalled ? "MobileCLIP, downloaded" : "Can't be loaded"
        case let .downloading(received, total)?: return "Downloading \(size(received)) of \(size(total))"
        case .waitingForWiFi?: return "Waiting for Wi-Fi"
        case .installing?: return "Installing"
        case .failed?: return "Download failed"
        default: return "Not downloaded"
        }
    }

    private func size(_ bytes: Int64) -> String {
        bytes.formatted(.byteCount(style: .file))
    }

    /// The transfers go on in the background by themselves; the background time covers compiling if the user leaves
    /// just then. Then starts indexing.
    private func install() async {
        let background = BackgroundTime("MobileCLIP download")
        defer { background.end() }
        do {
            try await ClipModelDownload.shared.install()
            await PhotoIndex.shared.startIndexing()
        } catch {}
        await refresh()
    }

    private func refresh() async {
        if !bundled { download = await ClipModelDownload.shared.state() }
        status = await PhotoIndex.shared.status()
    }
}

/// Time iOS gives a suspended app to finish something, ended once, by us or when it runs out.
@MainActor
private final class BackgroundTime {
    private var id = UIBackgroundTaskIdentifier.invalid

    init(_ name: String) {
        id = UIApplication.shared.beginBackgroundTask(withName: name) { [weak self] in self?.end() }
    }

    func end() {
        guard id != .invalid else { return }
        UIApplication.shared.endBackgroundTask(id)
        id = .invalid
    }
}
