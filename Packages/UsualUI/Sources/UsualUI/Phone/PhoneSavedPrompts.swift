#if os(iOS)
    import HermesKit
    import SwiftUI

    /// Saved prompts on iPhone, from the message box's `+`: tap one to put it after what's typed. You
    /// can save what's in the box, write a new one, change one, or swipe it away.
    struct PhoneSavedPrompts: View {
        let library: SavedPromptLibrary
        /// What's typed in the box, which can be saved as it is.
        let draft: String
        let insert: (SavedPrompt) -> Void

        private struct Edit: Identifiable {
            let id = UUID()
            var prompt: SavedPrompt?
            var title = ""
            var text = ""
        }

        @State private var editing: Edit?
        @State private var query = ""
        @Environment(\.dismiss) private var dismiss

        private var shown: [SavedPrompt] {
            let words = query.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !words.isEmpty else { return library.prompts }
            return library.prompts.filter {
                $0.title.localizedCaseInsensitiveContains(words) || $0.text.localizedCaseInsensitiveContains(words)
            }
        }

        private var draftToSave: String? {
            draft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? nil : draft
        }

        var body: some View {
            NavigationStack {
                List {
                    if let draftToSave, query.isEmpty {
                        Button("Save What's in the Box", systemImage: "bookmark") {
                            editing = Edit(text: draftToSave)
                        }
                        .listRowSeparator(.hidden)
                    }
                    ForEach(shown) { prompt in row(prompt) }
                }
                .listStyle(.plain)
                .searchable(text: $query, prompt: Text("Search saved prompts"))
                .overlay {
                    if library.prompts.isEmpty, draftToSave == nil {
                        ContentUnavailableView {
                            Label("No Saved Prompts", systemImage: "bookmark")
                        } description: {
                            Text("Save the messages you send often, and put them in the box from here.")
                        } actions: {
                            Button("New Prompt") { editing = Edit() }.buttonStyle(.bordered)
                        }
                    } else if shown.isEmpty, !query.isEmpty {
                        ContentUnavailableView.search(text: query)
                    }
                }
                .navigationTitle("Saved Prompts")
                .navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    ToolbarItem(placement: .cancellationAction) {
                        Button {
                            dismiss()
                        } label: {
                            Image(systemName: "xmark")
                        }
                        .accessibilityLabel(Text("Close"))
                    }
                    ToolbarItem(placement: .primaryAction) {
                        Button {
                            editing = Edit()
                        } label: {
                            Image(systemName: "plus")
                        }
                        .accessibilityLabel(Text("New Prompt"))
                    }
                }
                .sheet(item: $editing) { edit in
                    PhonePromptEditor(title: edit.title, text: edit.text) { title, text in
                        library.save(edit.prompt?.id, title: title, text: text) != nil
                    }
                }
            }
            .presentationDetents([.medium, .large])
            .presentationDragIndicator(.visible)
        }

        private func row(_ prompt: SavedPrompt) -> some View {
            Button {
                library.used(prompt.id)
                insert(prompt)
                dismiss()
            } label: {
                VStack(alignment: .leading, spacing: 3) {
                    Text(verbatim: prompt.displayTitle)
                        .scaledFont(size: 17)
                        .foregroundStyle(Theme.ink)
                        .lineLimit(1)
                    Text(verbatim: prompt.text)
                        .scaledFont(size: 14)
                        .foregroundStyle(Theme.secondaryInk)
                        .lineLimit(2)
                }
                .naturalTextDirection()
                .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
                .contentShape(Rectangle())
            }
            .listRowSeparator(.hidden)
            .accessibilityHint(Text("Puts it in the message box"))
            .swipeActions(edge: .trailing) {
                Button("Delete", systemImage: "trash", role: .destructive) { _ = library.remove(prompt.id) }
                editButton(prompt).tint(.gray)
            }
            .contextMenu {
                editButton(prompt)
                Button("Delete", systemImage: "trash", role: .destructive) { _ = library.remove(prompt.id) }
            }
        }

        private func editButton(_ prompt: SavedPrompt) -> some View {
            Button("Edit", systemImage: "pencil") {
                editing = Edit(prompt: prompt, title: prompt.title, text: prompt.text)
            }
        }
    }

    private struct PhonePromptEditor: View {
        @State var title: String
        @State var text: String
        /// Whether it was kept.
        let save: (String, String) -> Bool
        @State private var failed = false
        @Environment(\.dismiss) private var dismiss

        var body: some View {
            NavigationStack {
                Form {
                    TextField("Name (optional)", text: $title).textInputTint()
                    TextField("Prompt", text: $text, axis: .vertical).lineLimit(5...14).textInputTint()
                    if failed {
                        Text("Couldn't save it. Try again.").foregroundStyle(Theme.danger)
                    }
                }
                .navigationTitle("Saved Prompt")
                .navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                    ToolbarItem(placement: .confirmationAction) {
                        Button("Save") {
                            if save(title, text) { dismiss() } else { failed = true }
                        }
                        .disabled(text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                    }
                }
            }
            .presentationDetents([.medium, .large])
        }
    }
#endif
