import Foundation

/// Locates packaged resources. `Scripts/build-app.sh` copies them into `Contents/Resources`.
///
/// This avoids SwiftPM's `Bundle.module`, whose generated accessor calls `fatalError` when an app
/// runs outside its build folder.
enum BundledResources {
    static func vendorDatabaseURL(in resources: URL? = Bundle.main.resourceURL) -> URL? {
        existing("OUI/vendors.tsv", in: resources)
    }

    static func vendorLogosURL(in resources: URL? = Bundle.main.resourceURL) -> URL? {
        existing("VendorLogos/logos.json", in: resources)
    }

    private static func existing(_ path: String, in resources: URL?) -> URL? {
        guard let url = resources?.appendingPathComponent(path), FileManager.default.fileExists(atPath: url.path)
        else { return nil }
        return url
    }
}
