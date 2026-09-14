import Foundation
import Testing
import UIKit
@testable import WarRoom

struct LockerMessageTests {
    private let league = UUID(uuidString: "10000000-0000-0000-0000-000000000001")!
    private let user = UUID(uuidString: "20000000-0000-0000-0000-000000000002")!

    private func decode(body: String, imagePath: String? = nil, reply: UUID? = nil) throws -> LockerMessage {
        var row: [String: Any] = ["id": UUID().uuidString, "league_id": league.uuidString,
                                 "user_id": user.uuidString, "body": body,
                                 "created_at": "2026-09-14T12:00:00Z", "locker_message_reactions": []]
        if let imagePath { row["image_path"] = imagePath }
        if let reply { row["reply_to_id"] = reply.uuidString }
        return try JSONDecoder().decode(LockerMessage.self, from: JSONSerialization.data(withJSONObject: row))
    }

    @Test func existingTextPostsDecodeWithoutNewColumns() throws {
        let message = try decode(body: "Your lock was terrible")
        #expect(message.replyToId == nil)
        #expect(message.photoPath == nil)
        #expect(message.displayBody == "Your lock was terrible")
    }

    @Test func photoCaptionsAndRepliesSurviveDecoding() throws {
        let path = "\(league.uuidString.lowercased())/\(user.uuidString.lowercased())/\(UUID().uuidString.lowercased()).jpg"
        let parent = UUID()
        let message = try decode(body: "Receipts from Saturday", imagePath: path, reply: parent)
        #expect(message.photoPath == path)
        #expect(message.displayBody == "Receipts from Saturday")
        #expect(message.replyToId == parent)
        #expect(try decode(body: "Photo", imagePath: path).replyPreview == "Photo")
        let legacy = try decode(body: "WR_IMG|\(path)")
        #expect(legacy.photoPath == path)
        #expect(legacy.displayBody.isEmpty)
    }

    @Test func photosCannotRedirectToAnotherLeagueAuthorOrWebsite() throws {
        let file = UUID().uuidString.lowercased() + ".jpg"
        let valid = "\(league.uuidString.lowercased())/\(user.uuidString.lowercased())/\(file)"
        for path in ["https://example.com/image.jpg", "../\(valid)",
                     "\(UUID().uuidString.lowercased())/\(user.uuidString.lowercased())/\(file)",
                     "\(league.uuidString.lowercased())/\(UUID().uuidString.lowercased())/\(file)",
                     valid + "?token=other", valid.replacingOccurrences(of: ".jpg", with: ".svg")] {
            #expect(try decode(body: "Photo", imagePath: path).photoPath == nil)
        }
    }

    @Test @MainActor func photoPreparationProducesBoundedJPEGAndRejectsInvalidData() throws {
        let renderer = UIGraphicsImageRenderer(size: CGSize(width: 3000, height: 1500))
        let input = renderer.pngData { context in UIColor.red.setFill(); context.fill(CGRect(x: 0, y: 0, width: 3000, height: 1500)) }
        let prepared = try LockerPhotoPolicy.prepare(input)
        let image = try #require(UIImage(data: prepared))
        #expect(max(image.size.width, image.size.height) <= 2048)
        #expect(prepared.count <= LockerPhotoPolicy.maxBytes)
        #expect(prepared.starts(with: [0xff, 0xd8]))
        #expect(throws: (any Error).self) { try LockerPhotoPolicy.prepare(Data("not an image".utf8)) }
    }
}
