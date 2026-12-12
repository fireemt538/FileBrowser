import Foundation
import SwiftUI
import UniformTypeIdentifiers

struct FileEntry: Identifiable, Hashable {
    let url: URL
    let name: String
    let isDirectory: Bool
    let size: Int64
    let modified: Date
    var id: String { url.path }
}

enum FS {
    static let roots: [String] = [
        "/private/var/mobile/Media",
        "/private/var/mobile/Containers/Data/Application",
        "/private/var/mobile/Containers/Shared/AppGroup",
        "/private/var/mobile/Containers/Data/PluginKitPlugin",
        "/private/var/mobile/Containers/Data/InternalDaemon",
        "/private/var/mobile/Containers/Shared/SystemGroup",
        "/private/var/mobile/Containers/Data/System",
        "/private/var/mobile/Containers/Data/Protected",
    ]

    static func list(_ path: String, showHidden: Bool) -> [FileEntry] {
        let keys: [URLResourceKey] = [.isDirectoryKey, .fileSizeKey, .contentModificationDateKey]
        let opts: FileManager.DirectoryEnumerationOptions = showHidden ? [] : [.skipsHiddenFiles]
        guard let urls = try? FileManager.default.contentsOfDirectory(
            at: URL(fileURLWithPath: path), includingPropertiesForKeys: keys, options: opts) else { return [] }

        return urls.compactMap { url -> FileEntry? in
            guard let v = try? url.resourceValues(forKeys: Set(keys)) else { return nil }
            return FileEntry(url: url,
                             name: url.lastPathComponent,
                             isDirectory: v.isDirectory ?? false,
                             size: Int64(v.fileSize ?? 0),
                             modified: v.contentModificationDate ?? .distantPast)
        }
        .sorted { lhs, rhs in
            if lhs.isDirectory != rhs.isDirectory { return lhs.isDirectory }
            return lhs.name.localizedCaseInsensitiveCompare(rhs.name) == .orderedAscending
        }
    }

    /// Bundle id from a container's MCM metadata, when present.
    static func owner(of dir: URL) -> String? {
        let p = dir.appendingPathComponent(".com.apple.mobile_container_manager.metadata.plist")
        guard let d = try? Data(contentsOf: p),
              let pl = try? PropertyListSerialization.propertyList(from: d, format: nil) as? [String: Any]
        else { return nil }
        return pl["MCMMetadataIdentifier"] as? String
    }

    static func humanSize(_ n: Int64) -> String {
        ByteCountFormatter.string(fromByteCount: n, countStyle: .file)
    }

    static func readable(_ url: URL) -> Bool { FileManager.default.isReadableFile(atPath: url.path) }
    static func writable(_ url: URL) -> Bool { FileManager.default.isWritableFile(atPath: url.path) }
}

struct DocumentPicker: UIViewControllerRepresentable {
    let onPick: (URL) -> Void

    func makeUIViewController(context: Context) -> UIDocumentPickerViewController {
        let vc = UIDocumentPickerViewController(forOpeningContentTypes: [.item], asCopy: true)
        vc.allowsMultipleSelection = true
        vc.delegate = context.coordinator
        return vc
    }
    func updateUIViewController(_ vc: UIDocumentPickerViewController, context: Context) {}
    func makeCoordinator() -> Coordinator { Coordinator(onPick: onPick) }

    final class Coordinator: NSObject, UIDocumentPickerDelegate {
        let onPick: (URL) -> Void
        init(onPick: @escaping (URL) -> Void) { self.onPick = onPick }
        func documentPicker(_ c: UIDocumentPickerViewController, didPickDocumentsAt urls: [URL]) {
            urls.forEach(onPick)
        }
    }
}

enum ZipError: LocalizedError {
    case badArchive, inflate, unsupported
    var errorDescription: String? {
        switch self {
        case .badArchive: return "Not a valid zip"
        case .inflate: return "Decompression failed"
        case .unsupported: return "Unsupported compression method"
        }
    }
}

enum Zip {
    private static let table: [UInt32] = {
        (0..<256).map { i -> UInt32 in
            var c = UInt32(i)
            for _ in 0..<8 { c = (c & 1) != 0 ? (0xEDB88320 ^ (c >> 1)) : (c >> 1) }
            return c
        }
    }()

    static func crc32(_ d: Data) -> UInt32 {
        var c: UInt32 = 0xFFFFFFFF
        for b in d { c = table[Int((c ^ UInt32(b)) & 0xFF)] ^ (c >> 8) }
        return c ^ 0xFFFFFFFF
    }

    private static func le16(_ v: UInt16) -> Data { withUnsafeBytes(of: v.littleEndian) { Data($0) } }
    private static func le32(_ v: UInt32) -> Data { withUnsafeBytes(of: v.littleEndian) { Data($0) } }

    private static func flatten(_ url: URL, prefix: String) -> [(String, Data?)] {
        var out: [(String, Data?)] = []
        let isDir = (try? url.resourceValues(forKeys: [.isDirectoryKey]))?.isDirectory ?? false
        let name = prefix + url.lastPathComponent
        if isDir {
            out.append((name + "/", nil))
            let kids = (try? FileManager.default.contentsOfDirectory(
                at: url, includingPropertiesForKeys: nil, options: [.skipsHiddenFiles])) ?? []
            for k in kids { out += flatten(k, prefix: name + "/") }
        } else {
            out.append((name, try? Data(contentsOf: url)))
        }
        return out
    }

    static func create(_ urls: [URL], in dir: URL) throws -> URL {
        var body = Data()
        var central = Data()
        var count: UInt16 = 0

        for url in urls {
            for (name, data) in flatten(url, prefix: "") {
                let bytes = data ?? Data()
                let nameData = Data(name.utf8)
                let crc = crc32(bytes)
                let offset = UInt32(body.count)
                guard nameData.count < 0xFFFF else { continue }

                body += le32(0x04034b50) + le16(20) + le16(0x0800) + le16(0)
                body += le16(0) + le16(0) + le32(crc)
                body += le32(UInt32(bytes.count)) + le32(UInt32(bytes.count))
                body += le16(UInt16(nameData.count)) + le16(0) + nameData + bytes

                central += le32(0x02014b50) + le16(20) + le16(20) + le16(0x0800)
                central += le16(0) + le16(0) + le32(crc)
                central += le32(UInt32(bytes.count)) + le32(UInt32(bytes.count))
                central += le16(UInt16(nameData.count)) + le16(0) + le16(0)
                central += le16(0) + le16(0) + le32(0) + le32(offset) + nameData
                count += 1
            }
        }

        let cdOffset = UInt32(body.count)
        body += central
        body += le32(0x06054b50) + le16(0) + le16(0)
        body += le16(count) + le16(count) + le32(UInt32(central.count)) + le32(cdOffset) + le16(0)

        let stamp = Int(Date().timeIntervalSince1970)
        let dest = dir.appendingPathComponent("Archive-\(stamp).zip")
        try body.write(to: dest, options: .atomic)
        return dest
    }

    static func extract(_ archive: URL, to dir: URL) throws {
        let data = try Data(contentsOf: archive)
        guard data.count > 22 else { throw ZipError.badArchive }

        var eocd = -1
        let limit = max(0, data.count - 66_000)
        var i = data.count - 22
        while i >= limit {
            if data[i] == 0x50, data[i + 1] == 0x4b, data[i + 2] == 0x05, data[i + 3] == 0x06 {
                eocd = i; break
            }
            i -= 1
        }
        guard eocd >= 0 else { throw ZipError.badArchive }

        func u16(_ o: Int) -> Int { Int(data[o]) | Int(data[o + 1]) << 8 }
        func u32(_ o: Int) -> Int { u16(o) | u16(o + 2) << 16 }

        let total = u16(eocd + 10)
        var p = u32(eocd + 16)

        for _ in 0..<total {
            guard p + 46 <= data.count, u32(p) == 0x02014b50 else { throw ZipError.badArchive }
            let method = u16(p + 10)
            let csize = u32(p + 20)
            let nameLen = u16(p + 28)
            let extraLen = u16(p + 30)
            let commentLen = u16(p + 32)
            let localOff = u32(p + 42)
            let name = String(decoding: data[(p + 46)..<(p + 46 + nameLen)], as: UTF8.self)
            p += 46 + nameLen + extraLen + commentLen

            guard localOff + 30 <= data.count, u32(localOff) == 0x04034b50 else { throw ZipError.badArchive }
            let dataStart = localOff + 30 + u16(localOff + 26) + u16(localOff + 28)
            guard dataStart + csize <= data.count else { throw ZipError.badArchive }

            let out = dir.appendingPathComponent(name)
            if name.hasSuffix("/") {
                try? FileManager.default.createDirectory(at: out, withIntermediateDirectories: true)
                continue
            }
            try? FileManager.default.createDirectory(at: out.deletingLastPathComponent(),
                                                     withIntermediateDirectories: true)

            let raw = data.subdata(in: dataStart..<(dataStart + csize))
            if method == 0 {
                try raw.write(to: out)
            } else if method == 8 {
                try inflate(raw).write(to: out)
            } else {
                throw ZipError.unsupported
            }
        }
    }

    static func inflate(_ src: Data) throws -> Data {
        var st = z_stream()
        guard inflateInit2_(&st, -15, ZLIB_VERSION, Int32(MemoryLayout<z_stream>.size)) == Z_OK else {
            throw ZipError.inflate
        }
        defer { inflateEnd(&st) }

        var out = Data()
        var chunk = [UInt8](repeating: 0, count: 65_536)

        try src.withUnsafeBytes { (raw: UnsafeRawBufferPointer) in
            guard let base = raw.bindMemory(to: Bytef.self).baseAddress else { return }
            st.next_in = UnsafeMutablePointer(mutating: base)
            st.avail_in = uInt(raw.count)

            while true {
                let status: Int32 = chunk.withUnsafeMutableBytes { buf -> Int32 in
                    st.next_out = buf.bindMemory(to: Bytef.self).baseAddress
                    st.avail_out = uInt(buf.count)
                    return zlib.inflate(&st, Z_NO_FLUSH)
                }
                if status != Z_OK && status != Z_STREAM_END { throw ZipError.inflate }
                let produced = chunk.count - Int(st.avail_out)
                if produced > 0 { out.append(contentsOf: chunk[0..<produced]) }
                if status == Z_STREAM_END { break }
                if produced == 0 && st.avail_in == 0 { break }
            }
        }
        return out
    }
}
