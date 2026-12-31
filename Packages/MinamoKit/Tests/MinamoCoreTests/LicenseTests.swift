import Foundation
import Testing
@testable import MinamoCore

struct LicenseTests {
    @Test func 取り込んだコードと同じライセンス文を同梱している() throws {
        let sources = URL(filePath: #filePath).deletingLastPathComponent().appending(path: "../../Sources").standardizedFileURL
        for license in License.all {
            let original = try String(contentsOf: sources.appending(path: "\(license.name)/License.txt"), encoding: .utf8)
            #expect(!license.text.isEmpty && license.text == original, "\(license.name) のライセンス文が元と違う")
        }
    }
}
