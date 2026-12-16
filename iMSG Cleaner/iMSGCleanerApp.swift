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
// The rest of this source file is not published.
