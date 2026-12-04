import RoostCore
import SwiftUI

struct ArchiveSettings: View {
  @Binding var nasFolder: Data?
  @State private var error: String?

  var body: some View {
    Form {
      Section("NAS-Archivordner") {
        Text(
          nasFolder.flatMap(NASArchiveFolder.displayPath)
            ?? (nasFolder == nil ? "Bei jedem Transfer auswählen" : "Ordner bitte erneut auswählen")
        )
        .textSelection(.enabled)
        HStack {
          Button(nasFolder == nil ? "Ordner auswählen …" : "Ordner ändern …") {
            let panel = NSOpenPanel()
            panel.canChooseDirectories = true
            panel.canChooseFiles = false
            panel.canCreateDirectories = true
            panel.prompt = "Als Archivziel verwenden"
            panel.message = "Wähle einen Ordner auf einer eingebundenen NAS-Freigabe."
            if let path = nasFolder.flatMap(NASArchiveFolder.displayPath) {
              panel.directoryURL = URL(fileURLWithPath: path, isDirectory: true)
            }
            guard panel.runModal() == .OK, let url = panel.url else { return }
            do { nasFolder = try NASArchiveFolder.bookmark(for: url) } catch {
              self.error = error.localizedDescription
            }
          }
          if nasFolder != nil {
            Button("Auswahl aufheben") { nasFolder = nil }
          }
        }
        Text("Neue Archive verwenden diesen Ordner, wenn das Paketrezept ihn zulässt.")
          .font(.callout).foregroundStyle(.secondary)
      }
    }
    .formStyle(.grouped).frame(width: 470).fixedSize(horizontal: false, vertical: true)
    .alert(
      "NAS-Archivordner",
      isPresented: Binding(get: { error != nil }, set: { if !$0 { error = nil } })
    ) {
      Button("Schließen") { error = nil }
    } message: {
      Text(error ?? "")
    }
  }
}
