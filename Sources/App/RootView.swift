import SwiftUI

struct RootView: View {
    @EnvironmentObject var state: AppState
    @State private var path: [String] = []
    @State private var showGrant = false
    @State private var showLog = false

    var body: some View {
        NavigationStack(path: $path) {
            Group {
                if let root = state.root {
                    DirView(path: root, stack: $path)
                } else {
                    VStack(spacing: 16) {
                        Image(systemName: "folder.badge.gearshape").font(.system(size: 44))
                        Text("No grant yet").font(.headline)
                        Text("Grant a root, then browse it like Filza.")
                            .font(.footnote).foregroundStyle(.secondary)
                            .multilineTextAlignment(.center)
                        Button("Grant a root") { showGrant = true }.buttonStyle(.borderedProminent)
                    }
                    .padding()
                }
            }
            .navigationTitle("BlobSlop")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button { showLog = true } label: { Image(systemName: "text.alignleft") }
                }
                ToolbarItem(placement: .topBarTrailing) {
                    Button { showGrant = true } label: { Image(systemName: "key.horizontal") }
                }
            }
            .navigationDestination(for: String.self) { DirView(path: $0, stack: $path) }
            .sheet(isPresented: $showGrant) { GrantView() }
            .sheet(isPresented: $showLog) { LogView() }
            .overlay(alignment: .bottom) {
                if let s = state.status {
                    Text(s).font(.caption2).padding(6)
                        .background(.thinMaterial, in: Capsule())
                        .padding(.bottom, 8)
                }
            }
        }
    }
}

struct DirView: View {
    let path: String
    @Binding var stack: [String]

    @EnvironmentObject var state: AppState
    @State private var entries: [FileEntry] = []
    @State private var tick = 0
    @State private var showImporter = false
    @State private var editing: FileEntry?
    @State private var renaming: FileEntry?
    @State private var renameText = ""
    @State private var newName = ""
    @State private var makeFolder = false
    @State private var error: String?

    private var here: URL { URL(fileURLWithPath: path) }

    var body: some View {
        List {
            Section {
                ForEach(entries) { entry in
                    row(entry)
                }
            } footer: {
                if entries.isEmpty { Text("Empty or unreadable").font(.caption) }
            }
        }
        .listStyle(.plain)
        .task(id: tick) { entries = FS.list(path, showHidden: state.showHidden) }
        .onAppear { tick += 1 }
        .navigationTitle((path as NSString).lastPathComponent)
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItemGroup(placement: .topBarTrailing) {
                Button {
                    state.showHidden.toggle(); tick += 1
                } label: { Image(systemName: state.showHidden ? "eye.slash" : "eye") }
                Menu {
                    Button("New folder") { newName = ""; makeFolder = true }
                    Button("Import from Files") { showImporter = true }
                    Button("Zip this folder") { zip([here]) }
                } label: { Image(systemName: "ellipsis.circle") }
            }
        }
        .refreshable { tick += 1 }
        .sheet(isPresented: $showImporter) {
            DocumentPicker { url in importFile(url) }
        }
        .sheet(item: $editing) { EditorView(file: $0) }
        .alert("Rename", isPresented: Binding(get: { renaming != nil }, set: { if !$0 { renaming = nil } })) {
            TextField("name", text: $renameText)
            Button("Cancel", role: .cancel) { renaming = nil }
            Button("Rename") { commitRename() }
        }
        .alert("New folder", isPresented: $makeFolder) {
            TextField("name", text: $newName)
            Button("Cancel", role: .cancel) {}
            Button("Create") { createFolder() }
        }
        .alert("Error", isPresented: Binding(get: { error != nil }, set: { if !$0 { error = nil } })) {
            Button("OK", role: .cancel) { error = nil }
        } message: { Text(error ?? "") }
    }

    @ViewBuilder
    private func row(_ entry: FileEntry) -> some View {
        HStack(spacing: 10) {
            Image(systemName: entry.isDirectory ? "folder" : icon(entry))
                .foregroundStyle(entry.isDirectory ? Color.accentColor : .secondary)
                .frame(width: 22)

            VStack(alignment: .leading, spacing: 2) {
                Text(entry.name).lineLimit(1).truncationMode(.middle)
                if entry.isDirectory, let owner = FS.owner(of: entry.url) {
                    Text(owner).font(.caption2).foregroundStyle(.secondary).lineLimit(1)
                } else if !entry.isDirectory {
                    Text(FS.humanSize(entry.size)).font(.caption2).foregroundStyle(.secondary)
                }
            }
            Spacer()
            if entry.isDirectory {
                Image(systemName: "chevron.right").font(.caption2).foregroundStyle(.tertiary)
            }
        }
        .contentShape(Rectangle())
        .onTapGesture {
            if entry.isDirectory { stack.append(entry.url.path) }
            else if isText(entry.url) { editing = entry }
            else { error = "No viewer for this type" }
        }
        .swipeActions(edge: .trailing) {
            Button(role: .destructive) { remove(entry) } label: { Label("Delete", systemImage: "trash") }
        }
        .swipeActions(edge: .leading) {
            Button { renameText = entry.name; renaming = entry } label: { Label("Rename", systemImage: "pencil") }
                .tint(.orange)
            Button { zip([entry.url]) } label: { Label("Zip", systemImage: "archivebox") }.tint(.indigo)
        }
        .contextMenu {
            Button("Copy path") { UIPasteboard.general.string = entry.url.path }
            if entry.url.pathExtension.lowercased() == "zip" {
                Button("Extract here") { unzip(entry) }
            }
        }
    }

    private func icon(_ e: FileEntry) -> String {
        let ext = e.url.pathExtension.lowercased()
        switch ext {
        case "png", "jpg", "jpeg", "heic", "gif", "webp": return "photo"
        case "zip", "ipa", "deb": return "archivebox"
        case "plist", "json", "xml": return "curlybraces"
        case "mov", "mp4": return "film"
        case "m4a", "mp3", "caf": return "waveform"
        default: return "doc.text"
        }
    }

    private func isText(_ url: URL) -> Bool {
        let ok: Set<String> = ["txt", "plist", "json", "xml", "sh", "md", "log", "conf", "strings", "js", "css", "html", "yml", "yaml"]
        return ok.contains(url.pathExtension.lowercased())
    }

    private func importFile(_ url: URL) {
        let dest = here.appendingPathComponent(url.lastPathComponent)
        do { try FileManager.default.copyItem(at: url, to: dest) } catch { self.error = error.localizedDescription }
        tick += 1
    }

    private func createFolder() {
        guard !newName.isEmpty else { return }
        do {
            try FileManager.default.createDirectory(at: here.appendingPathComponent(newName),
                                                    withIntermediateDirectories: false)
        } catch { self.error = error.localizedDescription }
        tick += 1
    }

    private func commitRename() {
        guard let target = renaming, !renameText.isEmpty else { return }
        let dest = target.url.deletingLastPathComponent().appendingPathComponent(renameText)
        do { try FileManager.default.moveItem(at: target.url, to: dest) }
        catch { self.error = error.localizedDescription }
        renaming = nil
        tick += 1
    }

    private func remove(_ entry: FileEntry) {
        do { try FileManager.default.removeItem(at: entry.url) }
        catch { self.error = error.localizedDescription }
        tick += 1
    }

    private func zip(_ urls: [URL]) {
        do { _ = try Zip.create(urls, in: here) }
        catch { self.error = error.localizedDescription }
        tick += 1
    }

    private func unzip(_ entry: FileEntry) {
        do { try Zip.extract(entry.url, to: here) }
        catch { self.error = error.localizedDescription }
        tick += 1
    }
}

struct GrantView: View {
    @EnvironmentObject var state: AppState
    @Environment(\.dismiss) private var dismiss
    @State private var custom = "/private/var/mobile/Media"

    var body: some View {
        NavigationStack {
            List {
                Section("Suggested roots") {
                    ForEach(FS.roots, id: \.self) { r in
                        Button(r) { run(r) }
                    }
                }
                Section("Custom path") {
                    TextField("/private/var/mobile/...", text: $custom)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                    Button("Grant") { run(custom) }
                }
                if !state.grants.isEmpty {
                    Section("Active grants") {
                        ForEach(state.grants, id: \.self) { g in
                            HStack {
                                Text(g).font(.caption).lineLimit(1).truncationMode(.middle)
                                Spacer()
                                Button("Drop", role: .destructive) { state.drop(g) }
                            }
                        }
                    }
                }
            }
            .navigationTitle("Grant access")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .topBarTrailing) { Button("Done") { dismiss() } } }
        }
    }

    private func run(_ target: String) {
        state.grant(target)
        dismiss()
    }
}

struct LogView: View {
    @EnvironmentObject var state: AppState
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 2) {
                    ForEach(Array(state.log.enumerated()), id: \.offset) { _, line in
                        Text(line).font(.system(size: 10, design: .monospaced))
                            .frame(maxWidth: .infinity, alignment: .leading)
                    }
                }
                .padding(8)
            }
            .navigationTitle("Escape log")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) { Button("Clear") { state.clearLog() } }
                ToolbarItem(placement: .topBarTrailing) { Button("Done") { dismiss() } }
            }
        }
    }
}
