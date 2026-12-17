import Foundation
import Observation

/// Notes belong to the signed-in reader. They are never part of a MessageBody or SendRequest.
struct PrivateNote: Decodable, Equatable, Identifiable, Sendable {
    let id: String
    /// The Worker returns null for the whole conversation.
    let messageId: String?
    let body: String
    let createdAt: Date
    let updatedAt: Date
}

struct PrivateNoteDraft: Identifiable {
    static let maxLength = 10_000

    let original: PrivateNote?
    var messageId: String?
    var text: String

    init(editing note: PrivateNote? = nil) {
        original = note
        messageId = note?.messageId
        text = note?.body ?? ""
    }

    var id: String { original?.id ?? "new" }

    var trimmed: String {
        text.replacingOccurrences(of: "\0", with: "").trimmingCharacters(in: .whitespacesAndNewlines)
    }

    // The Worker's JavaScript length limit counts UTF-16 code units.
    var tooLong: Bool { trimmed.utf16.count > Self.maxLength }
    var hasChanges: Bool { trimmed != (original?.body ?? "") }
    var canSave: Bool { hasChanges && !trimmed.isEmpty && !tooLong }
}

/// One reader's notes, loaded independently of the mail and reply composer.
@MainActor
@Observable
final class PrivateNotes {
    enum Phase {
        case idle, loading, ready, failed
    }

    let messageID: String
    private let client: APIClient
    private(set) var notes: [PrivateNote] = []
    private(set) var phase: Phase = .idle
    private(set) var isWriting = false

    init(messageID: String, client: APIClient) {
        self.messageID = messageID
        self.client = client
    }

    func load() async {
        guard phase == .idle || phase == .failed else { return }
        phase = .loading
        do {
            let response: NoteList = try await client.get(CookieAPIEndpoints.privateNotes(messageID: messageID))
            notes = response.notes
            phase = .ready
        } catch is CancellationError {
            phase = .idle
        } catch {
            phase = .failed
        }
    }

    func save(_ draft: PrivateNoteDraft) async throws {
        guard phase == .ready, !isWriting, draft.canSave else { throw APIError.invalidRequest }
        isWriting = true
        defer { isWriting = false }

        if let original = draft.original {
            guard let index = notes.firstIndex(where: { $0.id == original.id }) else { throw APIError.invalidRequest }
            let response: NoteResponse = try await client.patch(
                CookieAPIEndpoints.privateNotes, body: EditNote(id: original.id, body: draft.trimmed))
            notes[index] = response.note
        } else {
            let request = CreateNote(
                messageId: draft.messageId ?? messageID,
                scope: draft.messageId == nil ? "conversation" : "message",
                body: draft.trimmed)
            let response: NoteResponse = try await client.post(
                CookieAPIEndpoints.privateNotes, body: request, encoder: JSONEncoder())
            notes.append(response.note)
        }
    }

    func delete(_ note: PrivateNote) async throws {
        guard phase == .ready, !isWriting else { throw APIError.invalidRequest }
        isWriting = true
        defer { isWriting = false }
        try await client.delete(CookieAPIEndpoints.privateNote(id: note.id))
        notes.removeAll { $0.id == note.id }
    }
}

private struct NoteList: Decodable {
    let notes: [PrivateNote]
}

private struct NoteResponse: Decodable {
    let note: PrivateNote
}

private struct CreateNote: Encodable {
    let messageId: String
    let scope: String
    let body: String
}

private struct EditNote: Encodable {
    let id: String
    let body: String
}
