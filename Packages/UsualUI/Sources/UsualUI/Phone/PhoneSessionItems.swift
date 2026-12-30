#if os(iOS)
    import HermesKit
    import SwiftUI

    /// Pin and Archive, for a session's menus.
    struct PhoneSessionMarkButtons: View {
        let row: SessionRow
        let model: AppModel
        var archived: () -> Void = {}

        var body: some View {
            if !row.isArchived {
                Button(row.isPinned ? "Unpin" : "Pin", systemImage: row.isPinned ? "pin.slash" : "pin") {
                    withAnimation(.smooth(duration: 0.25)) { model.sessionMarks.setPinned(!row.isPinned, row.id) }
                }
            }
            Button(
                row.isArchived ? "Restore" : "Archive",
                systemImage: row.isArchived ? "arrow.uturn.backward" : "archivebox"
            ) {
                withAnimation(.smooth(duration: 0.25)) { model.sessionMarks.setArchived(!row.isArchived, row.id) }
                if !row.isArchived { archived() }
            }
        }
    }

    extension View {
        /// Asks for the session's new name.
        func renamesSession(_ row: Binding<SessionRow?>, model: AppModel?) -> some View {
            modifier(RenamesSession(row: row, model: model))
        }
    }

    private struct RenamesSession: ViewModifier {
        @Binding var row: SessionRow?
        let model: AppModel?
        @State private var name = ""

        func body(content: Content) -> some View {
            content
                .onChange(of: row) { _, row in if let row { name = row.name } }
                .alert(
                    "Rename Session", isPresented: Binding(get: { row != nil }, set: { if !$0 { row = nil } }),
                    presenting: row
                ) { row in
                    TextField("Session name", text: $name).textInputTint()
                    Button("Cancel", role: .cancel) {}
                    Button("Rename") {
                        // Left as it was isn't a name of yours: Hermes may still give it a better one.
                        if name != row.name { model?.sessionMarks.rename(row.id, to: name) }
                    }
                } message: { _ in
                    Text("The name shows only on this device. Leave it empty to use the session's own.")
                }
        }
    }
#endif
