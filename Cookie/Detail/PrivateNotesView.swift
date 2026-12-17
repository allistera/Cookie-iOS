import SwiftUI

/// The note text stays in native views, outside the message HTML and reply field.
struct PrivateNotesView: View {
    let model: PrivateNotes
    let thread: [ThreadMessage]

    @State private var expanded = false
    @State private var draft: PrivateNoteDraft?
    @State private var loadAttempt = 0

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            switch model.phase {
            case .idle, .loading:
                ProgressView("Loading private notes…")
            case .failed:
                Text("Couldn't load private notes.")
                Button("Retry") { loadAttempt += 1 }
                    .buttonStyle(.bordered)
            case .ready:
                if model.notes.isEmpty {
                    addButton
                } else {
                    savedNotes
                }
            }
        }
        .font(CookieFont.text(.regular, size: 15, relativeTo: .subheadline))
        .foregroundStyle(Color(.secondaryText))
        .task(id: loadAttempt) { await model.load() }
        .sheet(item: $draft) { item in
            PrivateNoteEditor(model: model, thread: thread, draft: item)
        }
    }

    private var addButton: some View {
        Button("Add private note", systemImage: "lock") {
            expanded = true
            draft = PrivateNoteDraft()
        }
        .frame(minHeight: 44)
        .accessibilityIdentifier("addPrivateNote")
    }

    private var savedNotes: some View {
        DisclosureGroup(isExpanded: $expanded) {
            VStack(alignment: .leading, spacing: 12) {
                Text("Only you can see these notes.")
                ForEach(model.notes) { note in
                    Divider()
                    HStack {
                        Text(subject(of: note.messageId, current: model.messageID, thread: thread))
                            .font(CookieFont.text(.semibold, size: 15, relativeTo: .subheadline))
                        Spacer()
                        Button("Edit") { draft = PrivateNoteDraft(editing: note) }
                            .frame(minWidth: 44, minHeight: 44)
                            .accessibilityIdentifier("editPrivateNote-\(note.id)")
                    }
                    Text(verbatim: note.body)
                        .font(CookieFont.text(.regular, size: 17, relativeTo: .body))
                        .foregroundStyle(Color(.primaryText))
                        .textSelection(.enabled)
                        .privacySensitive()
                    let date = note.updatedAt.formatted(date: .abbreviated, time: .shortened)
                    Text(note.updatedAt == note.createdAt ? date : String(localized: "Edited \(date)"))
                        .font(CookieFont.mono(size: 12, relativeTo: .caption))
                }
                addButton
            }
        } label: {
            HStack {
                Label("Private notes", systemImage: "lock.fill")
                Text(model.notes.count, format: .number)
            }
            .font(CookieFont.text(.semibold, size: 16, relativeTo: .body))
            .foregroundStyle(Color(.primaryText))
            .frame(minHeight: 44)
        }
    }
}

private struct PrivateNoteEditor: View {
    let model: PrivateNotes
    let thread: [ThreadMessage]
    // The sheet edits a snapshot. The saved row changes only after the Worker accepts the write.
    @State private var draft: PrivateNoteDraft
    @Environment(\.dismiss) private var dismiss
    @FocusState private var focused: Bool
    @State private var confirmingDelete = false
    @State private var operation: Operation?
    @State private var failure: Operation?

    private enum Operation: Equatable {
        case save, delete
    }

    init(model: PrivateNotes, thread: [ThreadMessage], draft: PrivateNoteDraft) {
        self.model = model
        self.thread = thread
        _draft = State(initialValue: draft)
    }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    if let original = draft.original {
                        LabeledContent(
                            "About", value: subject(of: original.messageId, current: model.messageID, thread: thread))
                    } else {
                        scopePicker
                    }
                    TextField("Write a note to yourself…", text: $draft.text, axis: .vertical)
                        .lineLimit(4...12)
                        .focused($focused)
                        .accessibilityIdentifier("privateNoteText")
                        .privacySensitive()
                } footer: {
                    Label("Only you can see this note. It won't be sent with your email.", systemImage: "lock")
                }
                if draft.tooLong {
                    Text("Notes can have up to \(PrivateNoteDraft.maxLength) characters.")
                        .foregroundStyle(.red)
                }
                if failure == .save {
                    Text("Couldn't save the note. Try again.")
                        .foregroundStyle(.red)
                } else if failure == .delete {
                    Text("Couldn't delete the note. Try again.")
                        .foregroundStyle(.red)
                }
                if draft.original != nil {
                    Button("Delete note", role: .destructive) { confirmingDelete = true }
                        .confirmationDialog(
                            "Delete this private note?", isPresented: $confirmingDelete, titleVisibility: .visible
                        ) {
                            Button("Delete", role: .destructive) { operation = .delete }
                        }
                }
            }
            .disabled(operation != nil)
            .navigationTitle("Private note")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }
                        .disabled(operation != nil)
                }
                ToolbarItem(placement: .confirmationAction) {
                    if operation != nil {
                        ProgressView()
                    } else {
                        Button("Save") { operation = .save }
                            .disabled(!draft.canSave)
                            .accessibilityIdentifier("savePrivateNote")
                    }
                }
            }
        }
        .interactiveDismissDisabled(draft.hasChanges || operation != nil)
        .onAppear { focused = true }
        .task(id: operation) {
            guard let operation else { return }
            await perform(operation)
        }
    }

    private var scopePicker: some View {
        Picker("About", selection: $draft.messageId) {
            Text("Whole conversation").tag(nil as String?)
            Text("This email").tag(Optional(model.messageID))
            ForEach(thread.filter { $0.id != model.messageID }, id: \.id) { message in
                Text(senderAndDate(message)).tag(Optional(message.id))
            }
        }
    }

    private func perform(_ action: Operation) async {
        failure = nil
        defer { operation = nil }
        do {
            switch action {
            case .save:
                try await model.save(draft)
            case .delete:
                guard let original = draft.original else { return }
                try await model.delete(original)
            }
            dismiss()
        } catch is CancellationError {
            return
        } catch {
            failure = action
        }
    }
}

private func subject(of messageID: String?, current: String, thread: [ThreadMessage]) -> String {
    guard let messageID else { return String(localized: "Whole conversation") }
    if messageID == current { return String(localized: "This email") }
    // Long conversations only include the most recent messages in the body response.
    guard let row = thread.first(where: { $0.id == messageID }) else { return String(localized: "Another email") }
    return senderAndDate(row)
}

private func senderAndDate(_ message: ThreadMessage) -> String {
    let name = message.fromName?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
    let sender = name.isEmpty ? message.fromAddress : name
    let date = message.sentAt.formatted(date: .abbreviated, time: .shortened)
    return String(localized: "\(sender), \(date)")
}
