import SwiftUI

enum ProfileColor: String, CaseIterable {
  case teal, blue, indigo, purple, rose, orange

  var tint: Color {
    switch self {
    case .teal: .teal
    case .blue: .blue
    case .indigo: .indigo
    case .purple: .purple
    case .rose: .pink
    case .orange: .orange
    }
  }
}

struct ProfileAvatar: View {
  let name: String
  let color: String
  let size: CGFloat

  private var initials: String {
    name.split(whereSeparator: \.isWhitespace).prefix(2).compactMap(\.first)
      .map { String($0).uppercased() }.joined()
  }

  var body: some View {
    let tint = (ProfileColor(rawValue: color) ?? .teal).tint
    Circle()
      .fill(tint.gradient.opacity(0.23))
      .overlay {
        if initials.isEmpty {
          Image(systemName: "person.fill")
        } else {
          Text(initials).lineLimit(1).minimumScaleFactor(0.5).padding(size * 0.09)
        }
      }
      .font(.system(size: size * 0.39, weight: .semibold, design: .rounded))
      .frame(width: size, height: size)
      .accessibilityHidden(true)
  }
}

struct ProfileEditor: View {
  let store: ProfileStore
  let profile: Profile?
  @Environment(\.dismiss) private var dismiss
  @FocusState private var focused: Bool
  @State private var name: String
  @State private var color: ProfileColor
  @State private var failure: String?

  init(store: ProfileStore, profile: Profile?) {
    self.store = store
    self.profile = profile
    _name = State(initialValue: profile?.name ?? "")
    _color = State(initialValue: ProfileColor(rawValue: profile?.color ?? "") ?? .teal)
  }

  var body: some View {
    VStack(spacing: 20) {
      Text(profile == nil ? "New Profile" : "Edit Profile").font(.title2.bold())
      ProfileAvatar(name: name, color: color.rawValue, size: 74)
      VStack(alignment: .leading, spacing: 6) {
        Text("Display name").font(.headline)
        TextField("Name or nickname", text: $name)
          .accessibilityLabel("Display name")
          .focused($focused)
          .controlSize(.large)
          .onChange(of: name) { failure = nil }
        if let failure {
          Label(failure, systemImage: "exclamationmark.circle").foregroundStyle(.red)
            .fixedSize(horizontal: false, vertical: true)
        } else {
          Text("Up to 40 characters").foregroundStyle(.secondary).font(.caption)
        }
      }
      HStack(spacing: 14) {
        ForEach(ProfileColor.allCases, id: \.self) { option in
          Button {
            color = option
          } label: {
            Circle().fill(option.tint.gradient).frame(width: 26, height: 26)
              .overlay {
                if color == option {
                  Image(systemName: "checkmark").bold().foregroundStyle(.white)
                    .shadow(radius: 1)
                }
              }
          }
          .buttonStyle(.plain)
          .accessibilityLabel("Profile color, \(option.rawValue.capitalized)")
          .accessibilityAddTraits(color == option ? .isSelected : [])
          .help(option.rawValue.capitalized)
        }
      }
      .accessibilityElement(children: .contain)
      .accessibilityLabel("Profile colors")
      HStack {
        Button("Cancel") { dismiss() }.keyboardShortcut(.cancelAction)
        Spacer()
        Button(profile == nil ? "Create Profile" : "Save Changes", action: save)
          .keyboardShortcut(.defaultAction)
          .disabled(name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
      }
    }
    .padding(26)
    .frame(width: 370)
    .onAppear { focused = true }
  }

  private func save() {
    do {
      if let profile {
        try store.update(profile, name: name, color: color.rawValue)
      } else {
        try store.create(name: name, color: color.rawValue)
      }
      dismiss()
    } catch {
      failure = error.localizedDescription
    }
  }
}
