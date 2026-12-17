import SwiftUI

struct ArchiveSettings: View {
  @AppStorage("archivePage") private var page = ArchivePage.overview
  @AppStorage("archivePeriod") private var period = ArchivePeriod.all

  var body: some View {
    Form {
      Section {
        Picker("Default view", selection: $page) {
          ForEach(ArchivePage.allCases, id: \.self) { Text($0.rawValue).tag($0) }
        }
        Picker("Default date range", selection: $period) {
          ForEach(ArchivePeriod.allCases.filter { $0 != .custom }, id: \.self) {
            Text($0.rawValue).tag($0)
          }
        }
      } header: {
        Text("Archive")
      } footer: {
        Text(
          "Applies when you open the archive or switch profiles. CSV exports always ask for profiles and dates."
        )
      }
      Button("Restore Defaults") {
        page = .overview
        period = .all
      }.disabled(page == .overview && period == .all)
    }.formStyle(.grouped).frame(width: 420, height: 260)
  }
}
