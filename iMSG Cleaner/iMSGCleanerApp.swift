import Quartz
import SwiftUI

@main
struct iMSGCleanerApp: App {
    var body: some Scene {
        WindowGroup {
            CleanerView()
        }
        .defaultSize(width: 1120, height: 820)
        .commands {
            CommandGroup(replacing: .newItem) {}
            #if IMSG_ISSUER
            CommandMenu("License") {
                Button("Issue License…") { LicenseIssuerPanel.show() }
            }
            #endif
        }
    }
}

private struct CleanerView: View {
    @State private var keyword = ""
    @State private var messages: [MessageHit] = []
    @State private var searchedTerm: String?
    @State private var attachments: [AttachmentHit] = []
    @State private var listedMinimum: Int?
    @State private var selection = Set<AttachmentHit.ID>()
    @State private var minimumMB = 10
    @State private var customMB = "50"
    @State private var busy = false
    @State private var status = "Database: ~/Library/Messages/chat.db"
    @State private var needsSettings = false
    @State private var confirmTrash = false
    @State private var viewing: AttachmentHit?
    @State private var licenseCode = ""
    @State private var licensed = LicenseCenter.isLicensed

    var body: some View {
        VStack(spacing: 0) {
            header
            Divider()
            VSplitView {
                searchSection
                    .frame(minHeight: 240)
                largeSection
                    .frame(minHeight: 280)
            }
            footer
        }
        .frame(minWidth: 920, minHeight: 640)
        .background(Color(nsColor: .windowBackgroundColor))
        .alert("Move the selected files to the Trash?", isPresented: $confirmTrash) {
            Button("Move to Trash", role: .destructive) { trashSelected() }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("\(selection.count) listed attachments. The conversations stay in Messages. You can put the files back from the Trash.")
        }
        .sheet(item: $viewing) { row in
            AttachmentSheet(row: row) { viewing = nil }
        }
    }

    private var header: some View {
        ZStack {
            HStack(alignment: .center, spacing: 16) {
                VStack(alignment: .leading, spacing: 3) {
                    Text("iMSG Cleaner")
                        .font(.title2.weight(.semibold))
                    Text("Search the conversations, then clear the large attachments.")
                        .font(.callout)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
                .frame(maxWidth: 360, alignment: .leading)
                Spacer(minLength: 220)
                if needsSettings {
                    Button("System Settings…") { MessagesStore.openSystemSettings() }
                        .buttonStyle(.borderedProminent)
                }
            }
            MessageBubbles()
                .allowsHitTesting(false)
        }
        .padding(.horizontal, 20)
        .padding(.vertical, 12)
        .background(.bar)
    }

    private var searchSection: some View {
        VStack(alignment: .leading, spacing: 0) {
            sectionBar(title: "Search", symbol: "text.magnifyingglass") {
                if !messages.isEmpty {
                    Text("\(messages.count) results")
                        .font(.subheadline.monospacedDigit())
                        .foregroundStyle(.secondary)
                }
            }

            HStack(spacing: 8) {
                TextField("Word or phrase", text: $keyword)
                    .textFieldStyle(.roundedBorder)
                    .onSubmit { runSearch() }
                Button("Search") { runSearch() }
                    .buttonStyle(.borderedProminent)
                    .disabled(busy || keyword.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                Button("Export") { runExport() }
                    .disabled(busy || keyword.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            }
            .padding(.horizontal, 16)
            .padding(.bottom, 4)

            Text("Export writes ~/Desktop/messages_search.txt and opens it.")
                .font(.caption)
                .foregroundStyle(.secondary)
                .padding(.horizontal, 16)
                .padding(.bottom, 10)

            Divider()

            if messages.isEmpty {
                ContentUnavailableView {
                    Label(searchedTerm == nil ? "Search Messages" : "No messages", systemImage: "text.magnifyingglass")
                } description: {
                    if let searchedTerm {
                        Text("Nothing in Messages contains “\(searchedTerm)”.")
                    } else {
                        Text("Type a word or phrase. The date, contact, and message stay in the list.")
                    }
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                Table(messages) {
                    TableColumn("Date") { row in
                        Text(row.date)
                            .lineLimit(1)
                            .font(.body.monospacedDigit())
                    }
                    .width(min: 150, ideal: 180)
                    TableColumn("Contact") { row in
                        Text(row.contact)
                            .lineLimit(1)
                    }
                    .width(min: 140, ideal: 200)
                    TableColumn("Message") { row in
                        Text(row.message)
                            .lineLimit(3)
                            .textSelection(.enabled)
                    }
                }
                .tableStyle(.inset(alternatesRowBackgrounds: true))
            }
        }
        .background(Color(nsColor: .controlBackgroundColor))
    }

    private var largeSection: some View {
        VStack(alignment: .leading, spacing: 0) {
            sectionBar(title: "Large attachments", symbol: "doc.zipper") {
                Text(largeSummary)
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }

            HStack(spacing: 8) {
                sizeButton("Larger than 10 MB", mb: 10, bytes: MessagesStore.tenMB)
                sizeButton("Larger than 50 MB", mb: 50, bytes: MessagesStore.fiftyMB)
                HStack(spacing: 6) {
                    TextField("MB", text: $customMB)
                        .frame(width: 56)
                        .textFieldStyle(.roundedBorder)
                        .multilineTextAlignment(.trailing)
                        .onSubmit { loadCustom() }
                    Text("MB")
                        .foregroundStyle(.secondary)
                    Button("List") { loadCustom() }
                        .disabled(busy)
                }
                Spacer(minLength: 12)
                Button("View") { viewSelected() }
                    .disabled(selection.isEmpty)
                Button("Show in Finder") { revealSelected() }
                    .disabled(selection.isEmpty)
                Button("Move to Trash", role: .destructive) { confirmTrash = true }
                    .disabled(selection.isEmpty || busy)
            }
            .padding(.horizontal, 16)
            .padding(.bottom, 8)

            Text(selectionHint)
                .font(.caption)
                .foregroundStyle(.secondary)
                .lineLimit(1)
                .padding(.horizontal, 16)
                .padding(.bottom, 10)

            Divider()

            if attachments.isEmpty {
                ContentUnavailableView {
                    Label(listedMinimum == nil ? "Attachments in Messages" : "No files this large", systemImage: "doc.zipper")
                } description: {
                    if let listedMinimum {
                        Text("Nothing stored with Messages is larger than \(listedMinimum) MB.")
                    } else {
                        Text("List files over 10 MB, 50 MB, or a size you type. Double-click a row to open it. The conversations stay in Messages.")
                    }
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                Table(attachments, selection: $selection) {
                    TableColumn("MB") { row in
                        attachmentCell(row) {
                            Text(String(format: "%.2f", row.sizeMB))
                                .monospacedDigit()
                        }
                    }
                    .width(min: 70, ideal: 80)
                    TableColumn("Type") { row in
                        attachmentCell(row) {
                            Text(row.type)
                                .lineLimit(1)
                        }
                    }
                    .width(min: 120, ideal: 160)
                    TableColumn("Filename") { row in
                        attachmentCell(row) {
                            Text(row.filename)
                                .lineLimit(1)
                        }
                    }
                    .width(min: 160, ideal: 220)
                    TableColumn("Date") { row in
                        attachmentCell(row) {
                            Text(row.date)
                                .lineLimit(1)
                                .font(.body.monospacedDigit())
                        }
                    }
                    .width(min: 150, ideal: 180)
                    TableColumn("Path") { row in
                        attachmentCell(row) {
                            Text(row.filePath)
                                .lineLimit(1)
                                .font(.callout)
                                .foregroundStyle(.secondary)
                                .textSelection(.enabled)
                        }
                    }
                }
                .tableStyle(.inset(alternatesRowBackgrounds: true))
                .contextMenu(forSelectionType: AttachmentHit.ID.self) { ids in
                    if !ids.isEmpty {
                        Button("View") { openAttachments(ids) }
                        Button("Show in Finder") {
                            selection = ids
                            revealSelected()
                        }
                        Divider()
                        Button("Move to Trash", role: .destructive) {
                            selection = ids
                            confirmTrash = true
                        }
                    }
                } primaryAction: { ids in
                    openAttachments(ids)
                }
            }
        }
        .background(Color(nsColor: .controlBackgroundColor))
    }

    private func sectionBar<Trailing: View>(title: String, symbol: String, @ViewBuilder trailing: () -> Trailing) -> some View {
        HStack(spacing: 10) {
            Image(systemName: symbol)
                .font(.body.weight(.semibold))
                .foregroundStyle(Color.accentColor)
                .frame(width: 28, height: 28)
                .background(Color.accentColor.opacity(0.14), in: RoundedRectangle(cornerRadius: 7, style: .continuous))
            Text(title)
                .font(.headline)
            Spacer(minLength: 12)
            trailing()
        }
        .padding(.horizontal, 16)
        .padding(.top, 12)
        .padding(.bottom, 8)
    }

    private func sizeButton(_ title: String, mb: Int, bytes: Int) -> some View {
        Button(title) { loadLarge(bytes, label: mb) }
            .buttonStyle(.bordered)
            .tint(minimumMB == mb && listedMinimum != nil ? Color.accentColor : Color.secondary)
            .disabled(busy)
    }

    private var selectionHint: String {
        let chosen = attachments.filter { selection.contains($0.id) }
        if chosen.isEmpty {
            return "Double-click a row, or use View, to open the file."
        }
        if chosen.count == 1, let row = chosen.first {
            return "\(row.filename) · \(String(format: "%.2f", row.sizeMB)) MB · \(row.type)"
        }
        let mb = chosen.reduce(0.0) { $0 + $1.sizeMB }
        return "\(chosen.count) selected · \(String(format: "%.1f", mb)) MB"
    }

    private func attachmentCell<Content: View>(_ row: AttachmentHit, @ViewBuilder content: () -> Content) -> some View {
        content()
            .frame(maxWidth: .infinity, alignment: .leading)
    }

    private var footer: some View {
        VStack(spacing: 0) {
            Divider()
            HStack(alignment: .center, spacing: 12) {
                if busy {
                    ProgressView()
                        .controlSize(.small)
                }
                Text(status)
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    .lineLimit(2)
                    .textSelection(.enabled)
                Spacer(minLength: 8)
                licenseStatus
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 10)
            .background(.bar)
        }
    }

    @ViewBuilder
    private var licenseStatus: some View {
        #if IMSG_ISSUER
        if LicenseCenter.canIssue {
            Text("Owner copy. Search and cleanup stay available.")
                .font(.callout)
                .foregroundStyle(.secondary)
            Button("Issue License…") { LicenseIssuerPanel.show() }
                .buttonStyle(.borderedProminent)
        } else {
            buyerLicenseStatus
        }
        #else
        buyerLicenseStatus
        #endif
    }

    @ViewBuilder
    private var buyerLicenseStatus: some View {
        if licensed {
            Label("Licensed", systemImage: "checkmark.seal.fill")
                .font(.callout)
                .foregroundStyle(.secondary)
        } else {
            Text(trialLabel)
                .font(.callout)
                .foregroundStyle(.secondary)
                .monospacedDigit()
            TextField("License code", text: $licenseCode)
                .textFieldStyle(.roundedBorder)
                .frame(width: 280)
            Button("Unlock") { unlock() }
                .buttonStyle(.borderedProminent)
        }
    }

    private var trialLabel: String {
        let left = LicenseCenter.trialRemaining
        guard left > 0 else { return "Trial ended" }
        let hours = Int(left) / 3600
        let minutes = (Int(left) % 3600) / 60
        return String(format: "Trial %dh %dm", hours, minutes)
    }

    private var largeSummary: String {
        guard listedMinimum != nil || !attachments.isEmpty else {
            return "Size, type, name, date, and path"
        }
        let total = attachments.reduce(0.0) { $0 + $1.sizeMB }
        let picked = attachments.filter { selection.contains($0.id) }.reduce(0.0) { $0 + $1.sizeMB }
        return "\(attachments.count) files · \(String(format: "%.1f", total)) MB · \(String(format: "%.1f", picked)) MB selected"
    }

    private func viewSelected() {
        guard let row = attachments.first(where: { selection.contains($0.id) }) else { return }
        viewAttachment(row)
    }

    private func openAttachments(_ ids: Set<AttachmentHit.ID>) {
        guard let row = attachments.first(where: { ids.contains($0.id) }) else { return }
        selection = ids
        viewAttachment(row)
    }

    private func viewAttachment(_ row: AttachmentHit) {
        guard MessagesStore.fileURL(row) != nil else {
            status = "That file is not in Messages attachments."
            return
        }
        viewing = row
        status = "Viewing \(row.filename)."
    }

    private func allow() -> Bool {
        if LicenseCenter.canUse { return true }
        status = "The 24-hour trial is over. Paste a license code to keep using iMSG Cleaner."
        return false
    }

    private func unlock() {
        if LicenseCenter.activate(licenseCode) {
            licensed = true
            licenseCode = ""
            status = "License accepted."
        } else {
            status = "That code was not accepted."
        }
    }

    private func runSearch() {
        let term = keyword.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !term.isEmpty, allow() else { return }
        start("Searching for “\(term)”.") { done in
            let rows = try MessagesStore.search(keyword: term)
            done {
                messages = rows
                searchedTerm = term
                status = "\(rows.count) messages contain “\(term)”."
            }
        }
    }

    private func runExport() {
        let term = keyword.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !term.isEmpty, allow() else { return }
        start("Writing ~/Desktop/messages_search.txt.") { done in
            _ = try MessagesStore.exportSearch(keyword: term)
            done {
                status = "Exported the “\(term)” search to ~/Desktop/messages_search.txt."
            }
        }
    }

    private func loadLarge(_ bytes: Int, label: Int) {
        guard allow() else { return }
        minimumMB = label
        selection = []
        start("Listing attachments larger than \(label) MB.") { done in
            let rows = try MessagesStore.largeAttachments(minBytes: bytes)
            done {
                attachments = rows
                listedMinimum = label
                status = "\(rows.count) attachments are larger than \(label) MB."
            }
        }
    }

    private func loadCustom() {
        let digits = customMB.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let value = Int(digits), value > 0 else {
            status = "Enter a whole number of megabytes."
            return
        }
        loadLarge(value * 1_048_576, label: value)
    }

    private func revealSelected() {
        guard let row = attachments.first(where: { selection.contains($0.id) }) else { return }
        MessagesStore.reveal(row)
    }

    private func trashSelected() {
        guard allow() else { return }
        let chosen = attachments.filter { selection.contains($0.id) }
        let floor = minimumMB * 1_048_576
        let label = minimumMB
        start("Moving \(chosen.count) files to the Trash.") { done in
            let result = try MessagesStore.trashAttachments(chosen)
            let rows = try MessagesStore.largeAttachments(minBytes: floor)
            let mb = Double(result.bytes) / 1_048_576.0
            done {
                selection = []
                attachments = rows
                listedMinimum = label
                status = "Moved \(result.moved) files (\(String(format: "%.1f", mb)) MB) to the Trash. \(result.skipped) rows had no file in Attachments."
            }
        }
    }

    private func start(_ label: String, _ task: @escaping (@escaping (@escaping @MainActor () -> Void) -> Void) throws -> Void) {
        busy = true
        status = label
        needsSettings = false
        DispatchQueue.global(qos: .userInitiated).async {
            do {
                try task { apply in
                    DispatchQueue.main.async {
                        apply()
                        busy = false
                    }
                }
            } catch {
                DispatchQueue.main.async { show(error) }
            }
        }
    }

    private func show(_ error: Error) {
        busy = false
        status = error.localizedDescription
        if case StoreError.needsSettings = error {
            needsSettings = true
            MessagesStore.openSystemSettings()
        }
    }
}

private struct MessageBubbles: View {
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        VStack(spacing: 5) {
            HStack(spacing: 0) {
                bubble("Those videos", outgoing: false)
                Spacer(minLength: 36)
            }
            HStack(spacing: 0) {
                Spacer(minLength: 36)
                bubble("I'll clear them", outgoing: true)
            }
        }
        .frame(width: 188)
        .accessibilityHidden(true)
    }

    private func bubble(_ text: String, outgoing: Bool) -> some View {
        Text(text)
            .font(.system(size: 12, weight: .medium))
            .foregroundStyle(outgoing || scheme == .dark ? Color.white : Color.black)
            .padding(.leading, outgoing ? 11 : 14)
            .padding(.trailing, outgoing ? 14 : 11)
            .padding(.vertical, 6)
            .background(alignment: outgoing ? .bottomTrailing : .bottomLeading) {
                ZStack(alignment: outgoing ? .bottomTrailing : .bottomLeading) {
                    Capsule()
                    Circle()
                        .frame(width: 9, height: 9)
                        .offset(x: outgoing ? 1 : -1, y: 1)
                }
                .foregroundStyle(outgoing
                    ? Color(red: 0.04, green: 0.52, blue: 1)
                    : (scheme == .dark ? Color(white: 0.23) : Color(red: 0.91, green: 0.91, blue: 0.92)))
            }
    }
}

private struct AttachmentSheet: View {
    var row: AttachmentHit
    var close: () -> Void

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 12) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(row.filename.isEmpty ? "Attachment" : row.filename)
                        .font(.headline)
                        .lineLimit(1)
                    Text("\(row.type) · \(String(format: "%.2f", row.sizeMB)) MB · \(row.date)")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
                Spacer(minLength: 12)
                Button("Done", action: close)
                    .keyboardShortcut(.cancelAction)
            }
            .padding(16)
            Divider()
            if let url = MessagesStore.fileURL(row) {
                QuickLookPreview(url: url)
            } else {
                ContentUnavailableView("File missing", systemImage: "doc", description: Text("That attachment is no longer in Messages."))
            }
        }
        .frame(minWidth: 760, minHeight: 540)
    }
}

private struct QuickLookPreview: NSViewRepresentable {
    var url: URL

    func makeNSView(context: Context) -> QLPreviewView {
        let view = QLPreviewView(frame: .zero, style: .normal)!
        view.autostarts = true
        view.previewItem = url as NSURL
        return view
    }

    func updateNSView(_ view: QLPreviewView, context: Context) {
        if (view.previewItem as? NSURL)?.path != url.path {
            view.previewItem = url as NSURL
        }
    }
}
