import SwiftUI

struct EditorView: View {
    let file: FileEntry
    @Environment(\.dismiss) private var dismiss

    @State private var text = ""
    @State private var loaded = false
    @State private var error: String?
    @State private var dirty = false

    private let cap = 4 * 1024 * 1024

    var body: some View {
        NavigationStack {
            Group {
                if let error {
                    Text(error).font(.footnote).padding()
                } else if !loaded {
                    ProgressView()
                } else {
                    TextEditor(text: $text)
                        .font(.system(size: 12, design: .monospaced))
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                        .onChange(of: text) { _ in dirty = true }
                }
            }
            .navigationTitle(file.name)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) { Button("Close") { dismiss() } }
                ToolbarItem(placement: .topBarTrailing) {
                    Button("Save") { save() }.disabled(!loaded || !dirty)
                }
            }
            .task { load() }
        }
    }

    private func load() {
        defer { loaded = true }
        guard let attrs = try? FileManager.default.attributesOfItem(atPath: file.url.path),
              let size = attrs[.size] as? Int64 else { error = "Cannot stat file"; return }
        if size > Int64(cap) { error = "Too large (\(FS.humanSize(size)))"; return }
        guard let data = try? Data(contentsOf: file.url) else { error = "Unreadable"; return }
        guard let s = String(data: data, encoding: .utf8) else { error = "Not UTF-8"; return }
        text = s
        dirty = false
    }

    private func save() {
        do {
            try Data(text.utf8).write(to: file.url, options: .atomic)
            dirty = false
        } catch { self.error = error.localizedDescription }
    }
}
