import Foundation
import Testing

@testable import Cookie

private let conversationNote = """
    {"id":"n1","messageId":null,"body":"Keep the quote private",
    "createdAt":"2026-10-06T09:00:00.000Z","updatedAt":"2026-10-06T09:00:00.000Z"}
    """
private let earlierNote = """
    {"id":"n2","messageId":"earlier","body":"Ask about costs",
    "createdAt":"2026-10-06T10:00:00Z","updatedAt":"2026-10-06T10:00:00Z"}
    """

private actor NoteTransport {
    private var responses: [(Int, String)]
    private(set) var requests: [URLRequest] = []

    init(_ responses: [(Int, String)]) {
        self.responses = responses
    }

    nonisolated var client: APIClient {
        let tokens = TokenProvider(current: { "token" }, renewed: { "renewed" }, invalidate: {})
        return APIClient(tokens: tokens) { request in try await self.respond(to: request) }
    }

    private func respond(to request: URLRequest) throws -> (Data, URLResponse) {
        requests.append(request)
        guard let url = request.url, !responses.isEmpty else { throw URLError(.badURL) }
        let (status, json) = responses.removeFirst()
        guard let response = HTTPURLResponse(url: url, statusCode: status, httpVersion: nil, headerFields: nil)
        else { throw URLError(.badServerResponse) }
        return (Data(json.utf8), response)
    }
}

private func payload(_ request: URLRequest) throws -> [String: String] {
    try JSONDecoder().decode([String: String].self, from: #require(request.httpBody))
}

@MainActor
struct PrivateNotesTests {
    @Test func loadsConversationAndCreatesBothKindsOfNote() async throws {
        let transport = NoteTransport([
            (200, #"{"notes":[]}"#),
            (201, #"{"note":\#(conversationNote)}"#),
            (201, #"{"note":\#(earlierNote)}"#),
        ])
        let model = PrivateNotes(messageID: "current", client: transport.client)
        await model.load()
        #expect(model.phase == .ready)
        #expect(model.notes.isEmpty)

        var draft = PrivateNoteDraft()
        draft.text = "  Keep the quote private\n"
        try await model.save(draft)
        draft.messageId = "earlier"
        draft.text = "Ask about costs"
        try await model.save(draft)
        #expect(model.notes.map(\.messageId) == [nil, "earlier"])

        let requests = await transport.requests
        try #require(requests.count == 3)
        #expect(requests[0].url == CookieAPIEndpoints.privateNotes(messageID: "current").url)
        #expect(requests.map(\.httpMethod) == ["GET", "POST", "POST"])
        #expect(requests.allSatisfy { $0.value(forHTTPHeaderField: "Authorization") == "Bearer token" })
        #expect(requests.dropFirst().allSatisfy { $0.url == CookieAPIEndpoints.privateNotes.url })
        #expect(
            try payload(requests[1]) == [
                "scope": "conversation", "messageId": "current", "body": "Keep the quote private",
            ])
        #expect(try payload(requests[2]) == ["scope": "message", "messageId": "earlier", "body": "Ask about costs"])
    }

    @Test func editsInPlaceAndDeletesOnlyAfterConfirmationFromServer() async throws {
        let edited = earlierNote.replacingOccurrences(of: "Ask about costs", with: "Check invoice")
        let transport = NoteTransport([
            (200, #"{"notes":[\#(conversationNote),\#(earlierNote)]}"#),
            (500, "{}"), (200, #"{"note":\#(edited)}"#), (500, "{}"), (204, ""),
        ])
        let model = PrivateNotes(messageID: "current", client: transport.client)
        await model.load()
        let note = try #require(model.notes.last)
        var draft = PrivateNoteDraft(editing: note)
        #expect(!draft.canSave)
        draft.text = "Check invoice"
        await #expect(throws: APIError.server(status: 500)) { try await model.save(draft) }
        #expect(model.notes.last == note)
        #expect(!model.isWriting)
        try await model.save(draft)
        #expect(model.notes.map(\.body) == ["Keep the quote private", "Check invoice"])

        await #expect(throws: APIError.server(status: 500)) { try await model.delete(note) }
        #expect(model.notes.count == 2)
        try await model.delete(note)
        #expect(model.notes.map(\.id) == ["n1"])
        let requests = await transport.requests
        try #require(requests.count == 5)
        #expect(requests.map(\.httpMethod) == ["GET", "PATCH", "PATCH", "DELETE", "DELETE"])
        #expect(try payload(requests[2]) == ["id": "n2", "body": "Check invoice"])
        #expect(requests[4].url == CookieAPIEndpoints.privateNote(id: "n2").url)
        #expect(requests[4].httpBody == nil)
    }

    @Test func validatesPlainTextUsingTheWorkersLengthLimit() async {
        let transport = NoteTransport([(200, #"{"notes":[]}"#)])
        let model = PrivateNotes(messageID: "current", client: transport.client)
        await model.load()
        var draft = PrivateNoteDraft()
        draft.text = " \n\0 "
        #expect(!draft.canSave)
        await #expect(throws: APIError.invalidRequest) { try await model.save(draft) }
        draft.text = String(repeating: "🍪", count: 5000)
        #expect(draft.canSave)
        draft.text += "!"
        #expect(draft.tooLong)
        await #expect(throws: APIError.invalidRequest) { try await model.save(draft) }
        #expect(await transport.requests.count == 1)
    }

    @Test func aFailedLoadCanBeRetried() async {
        let transport = NoteTransport([(200, "{}"), (200, #"{"notes":[\#(earlierNote)]}"#)])
        let model = PrivateNotes(messageID: "current", client: transport.client)
        await model.load()
        #expect(model.phase == .failed)
        await model.load()
        #expect(model.phase == .ready)
        #expect(model.notes.first?.messageId == "earlier")
    }

    @Test func repliesExcludePrivateNotesAndTheirMetadata() async throws {
        let transport = NoteTransport([(200, #"{"notes":[\#(conversationNote),\#(earlierNote)]}"#), (200, "{}")])
        let client = transport.client
        let email = EmailSummary(
            id: "current", fromName: "Sam", fromAddress: "sam@example.com", subject: "Quote", snippet: nil,
            sentAt: Date(timeIntervalSince1970: 0), isUnread: false, priority: nil, labels: [], category: nil)
        let detail = EmailDetail(
            email: email, client: client, mailbox: Mailbox(client: client),
            initialBody: MessageBody(id: email.id, bodyHtml: nil, bodyText: "Please review."))
        await detail.privateNotes.load()
        #expect(detail.privateNotes.notes.count == 2)
        detail.openReply()
        detail.replyText = "Thanks"
        await detail.send()

        let request = try #require(await transport.requests.last)
        #expect(request.url == CookieAPIEndpoints.send.url)
        let sent = try payload(request)
        #expect(Set(sent.keys) == ["to", "subject", "text", "replyToMessageId", "requestId"])
        #expect(sent["text"] == "Thanks" + ReplyDraft.quotedText(original: email, bodyText: "Please review."))
        #expect(detail.reply == .sent)
    }
}
