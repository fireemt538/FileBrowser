import Foundation
import SwiftUI

final class AppState: ObservableObject {
    @Published var root: String?
    @Published var showHidden = false
    @Published var busy = false
    @Published var status: String?
    @Published var log: [String] = []
    @Published var grants: [String] = []

    private var tokens: [String: String] = [:]
    private var timer: Timer?

    private var storeURL: URL {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? URL(fileURLWithPath: NSTemporaryDirectory())
        try? FileManager.default.createDirectory(at: base, withIntermediateDirectories: true)
        return base.appendingPathComponent("tokens.json")
    }

    func bootstrap() {
        if let d = try? Data(contentsOf: storeURL),
           let m = try? JSONDecoder().decode([String: String].self, from: d) {
            tokens = m
        }
        for (path, token) in tokens where bs_consume(token) >= 0 {
            if !grants.contains(path) { grants.append(path) }
        }
        if let first = grants.first {
            root = first
            status = grants.count == 1 ? "restored 1 grant" : "restored \(grants.count) grants"
        }
        startPolling()
    }

    private func startPolling() {
        timer?.invalidate()
        timer = Timer.scheduledTimer(withTimeInterval: 0.5, repeats: true) { [weak self] _ in
            guard let self else { return }
            let lines = (bs_log_lines() as? [String]) ?? []
            if lines != self.log { self.log = lines }
        }
    }

    func grant(_ target: String) {
        guard !busy else { return }
        busy = true
        status = "escaping \(target)"

        DispatchQueue.global(qos: .userInitiated).async {
            var errPtr: UnsafeMutablePointer<CChar>?
            let rc = target.withCString { bs_grant($0, &errPtr) }
            let message = errPtr.map { String(cString: $0) } ?? "no error text"
            if let e = errPtr { free(e) }

            var issued: String?
            if rc == 0, let raw = bs_issue(target) {
                issued = String(cString: raw)
                free(raw)
            }

            DispatchQueue.main.async {
                self.busy = false
                guard rc == 0, let token = issued else {
                    self.status = "failed: \(message)"
                    return
                }
                self.tokens[target] = token
                self.persist()
                if !self.grants.contains(target) { self.grants.append(target) }
                self.root = target
                self.status = "granted \(target)"
            }
        }
    }

    func drop(_ target: String) {
        tokens.removeValue(forKey: target)
        grants.removeAll { $0 == target }
        persist()
        if root == target { root = grants.first }
    }

    private func persist() {
        if let d = try? JSONEncoder().encode(tokens) { try? d.write(to: storeURL, options: .atomic) }
    }

    func clearLog() { bs_clear_log(); log = [] }
}
