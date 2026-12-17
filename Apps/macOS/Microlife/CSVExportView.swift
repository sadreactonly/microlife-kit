import SwiftUI
import UniformTypeIdentifiers

private struct CSVDocument: FileDocument {
  static let readableContentTypes: [UTType] = [.commaSeparatedText]
  let data: Data

  init(data: Data) { self.data = data }

  init(configuration: ReadConfiguration) throws {
    guard let data = configuration.file.regularFileContents else {
      throw CocoaError(.fileReadCorruptFile)
    }
    self.data = data
  }

  func fileWrapper(configuration: WriteConfiguration) throws -> FileWrapper {
    FileWrapper(regularFileWithContents: data)
  }
}

struct CSVExportView: View {
  let rows: [StoredReading]
  let profiles: [Profile]
  @Environment(\.dismiss) private var dismiss
  @State private var owners: Set<UUID?> = []
  @State private var period: ArchivePeriod?
  @State private var end = ArchivePeriod.today()
  @State private var start = ArchivePeriod.today().addingTimeInterval(-29 * 86400)
  @State private var includeNames = false
  @State private var includeExcluded = false
  @State private var saving = false
  @State private var failed = false
  @State private var document: CSVDocument?

  private var preview: CSVExport? {
    guard !owners.isEmpty, let period else { return nil }
    let range =
      period.range(today: ArchivePeriod.today(), custom: start...end) ?? Date
      .distantPast...Date.distantFuture
    return CSVExport(
      rows: rows, profiles: profiles, owners: owners, range: range,
      includeExcluded: includeExcluded, includeNames: includeNames)
  }

  var body: some View {
    let export = preview
    VStack(alignment: .leading, spacing: 14) {
      Label("Export CSV", systemImage: "square.and.arrow.up").font(.title2.bold())
      if rows.contains(where: { $0.trashedAt == nil }) {
        Text("Profiles").font(.headline)
        ScrollView {
          VStack(alignment: .leading, spacing: 8) {
            ForEach(profiles, id: \.id) { profile in
              Toggle(profile.name, isOn: selection(profile.id))
            }
            Toggle("Unassigned", isOn: selection(nil))
          }.frame(maxWidth: .infinity, alignment: .leading).padding(6)
        }.frame(height: min(138, CGFloat(profiles.count + 1) * 28 + 12)).border(.separator)
        Picker("Date range", selection: $period) {
          Text("Choose dates…").tag(nil as ArchivePeriod?)
          ForEach(ArchivePeriod.allCases, id: \.self) { Text($0.rawValue).tag(Optional($0)) }
        }
        if period == .custom {
          HStack {
            DatePicker("From", selection: $start, in: ...end, displayedComponents: .date)
            DatePicker("Through", selection: $end, in: start..., displayedComponents: .date)
          }.environment(\.calendar, Calendar(identifier: .gregorian)).environment(\.timeZone, .gmt)
        }
        Toggle("Include profile names", isOn: $includeNames)
        Toggle("Include readings excluded from statistics", isOn: $includeExcluded)
        if let export {
          Text(
            export.count == 0
              ? "No matching readings. Change the profiles or dates."
              : "\(export.count) readings ready to export"
          ).font(.headline)
        } else {
          Text("Select at least one profile or Unassigned and choose dates.")
        }
        Text(
          "CSV files contain unencrypted health data. Save in a private location. Trash is always omitted."
        )
        .foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
      } else {
        Text("No readings to export. Import measurements or restore them from Trash first.")
      }
      HStack {
        Spacer()
        Button("Cancel") { dismiss() }.keyboardShortcut(.cancelAction)
        Button("Save CSV…") {
          guard let export, export.count > 0 else { return }
          document = CSVDocument(data: export.data)
          saving = true
        }.disabled((export?.count ?? 0) == 0).keyboardShortcut(.defaultAction)
      }
    }.padding(22).frame(width: 460)
      .fileExporter(
        isPresented: $saving, document: document, contentType: .commaSeparatedText,
        defaultFilename: "Measurements.csv"
      ) { result in
        document = nil
        switch result {
        case .success: dismiss()
        case .failure: failed = true
        }
      }
      .alert("Couldn’t save the CSV file", isPresented: $failed) {
        Button("OK", role: .cancel) {}
      } message: {
        Text("Check the folder permissions and available disk space, then try again.")
      }
  }

  private func selection(_ id: UUID?) -> Binding<Bool> {
    Binding(
      get: { owners.contains(id) },
      set: { selected in
        if selected { owners.insert(id) } else { owners.remove(id) }
      })
  }
}
