import Foundation

/// Locates packaged resources. `Scripts/build-app.sh` copies them into `Contents/Resources`.
///
/// This avoids SwiftPM's `Bundle.module`, whose generated accessor calls `fatalError` when an app
/// runs outside its build folder. Without the file, vendor lookup uses a small built-in table.
enum BundledResources {
    static func ouiSampleCSVURL(in resources: URL? = Bundle.main.resourceURL) -> URL? {
        guard let url = resources?.appendingPathComponent("OUI/oui-sample.csv"),
              FileManager.default.fileExists(atPath: url.path)
        else { return nil }
        return url
    }
}
