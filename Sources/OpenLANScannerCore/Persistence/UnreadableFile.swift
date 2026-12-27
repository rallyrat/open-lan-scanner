import Foundation

enum UnreadableFile {
    /// Copies a data file that failed to load to `<name>.unreadable`, without replacing an earlier copy.
    static func keepCopy(of url: URL) {
        let copy = url.appendingPathExtension("unreadable")
        guard !FileManager.default.fileExists(atPath: copy.path) else { return }
        try? FileManager.default.copyItem(at: url, to: copy)
    }
}
