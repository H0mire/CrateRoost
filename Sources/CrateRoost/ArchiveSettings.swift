import RoostCore
import SwiftUI

struct ArchiveSettings: View {
  @Binding var nasFolder: Data?
  @State private var error: String?

  var body: some View {
    Form {
      Section("NAS archive folder") {
        Text(
          nasFolder.flatMap(NASArchiveFolder.displayPath)
            ?? (nasFolder == nil ? "Ask for a folder each time" : "Select the folder again")
        )
        .textSelection(.enabled)
        HStack {
          Button(nasFolder == nil ? "Choose Folder…" : "Change Folder…") {
            let panel = NSOpenPanel()
            panel.canChooseDirectories = true
            panel.canChooseFiles = false
            panel.canCreateDirectories = true
            panel.prompt = "Use as Archive Destination"
            panel.message = "Select a folder on a mounted NAS share."
            if let path = nasFolder.flatMap(NASArchiveFolder.displayPath) {
              panel.directoryURL = URL(fileURLWithPath: path, isDirectory: true)
            }
            guard panel.runModal() == .OK, let url = panel.url else { return }
            do { nasFolder = try NASArchiveFolder.bookmark(for: url) } catch {
              self.error = error.localizedDescription
            }
          }
          if nasFolder != nil {
            Button("Clear Selection") { nasFolder = nil }
          }
        }
        Text("New archives use this folder when the package recipe allows it.")
          .font(.callout).foregroundStyle(.secondary)
      }
    }
    .formStyle(.grouped).frame(width: 470).fixedSize(horizontal: false, vertical: true)
    .alert(
      "NAS archive folder",
      isPresented: Binding(get: { error != nil }, set: { if !$0 { error = nil } })
    ) {
      Button("Close") { error = nil }
    } message: {
      Text(error ?? "")
    }
  }
}
