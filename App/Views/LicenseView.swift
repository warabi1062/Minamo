import MinamoCore
import SwiftUI

/// The third-party software in use, with the full text of each license.
struct LicenseView: View {
    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 24) {
                ForEach(License.all) { license in
                    VStack(alignment: .leading, spacing: 8) {
                        Text(license.name).font(.title2.bold())
                        Text(license.usage)
                        Link(license.page.absoluteString, destination: license.page)
                        Text(license.text).font(.callout).foregroundStyle(.secondary).padding(.top, 8)
                    }
                    .textSelection(.enabled)
                }
            }
            .padding(20)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }
}
