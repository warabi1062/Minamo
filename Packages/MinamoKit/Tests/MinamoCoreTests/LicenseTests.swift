import Foundation
import Testing
@testable import MinamoCore

struct LicenseTests {
    @Test func bundledLicenseMatchesTheIncludedCode() throws {
        let sources = URL(filePath: #filePath).deletingLastPathComponent().appending(path: "../../Sources").standardizedFileURL
        for license in License.all {
            let original = try String(contentsOf: sources.appending(path: "\(license.name)/License.txt"), encoding: .utf8)
            #expect(!license.text.isEmpty && license.text == original, "\(license.name): the license text differs from the original")
        }
    }
}
