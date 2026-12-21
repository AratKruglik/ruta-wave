import Catalog
import Foundation
import Playback
import Testing
@testable import InnerTube

@Suite struct WatchNextRatingTests {
    private static let fixtures = ["next-album", "next-radio", "next-no-lyrics"]

    private static func editingLikeButton(_ edit: (inout [String: JSONValue]) -> Void, in node: JSONValue) -> JSONValue {
        switch node {
        case .object(var object):
            if case .object(var renderer)? = object["likeButtonRenderer"] {
                edit(&renderer)
                object["likeButtonRenderer"] = .object(renderer)
            }
            return .object(object.mapValues { editingLikeButton(edit, in: $0) })
        case .array(let items):
            return .array(items.map { editingLikeButton(edit, in: $0) })
        default:
            return node
        }
    }

    @Test(arguments: fixtures) func overlayStatusIsParsed(_ name: String) throws {
        #expect(try WatchNext(next: Fixture.json(name)).rating == .indifferent)
    }

    @Test func likedOverlayParsesAsLike() throws {
        let liked = Self.editingLikeButton({ $0["likeStatus"] = .string("LIKE") }, in: try Fixture.json("next-radio"))
        #expect(try WatchNext(next: liked).rating == .like)
    }

    @Test func ratingNamesTheServedVideo() throws {
        let json = try Fixture.json("next-radio")
        let served = json["currentVideoEndpoint"]?["watchEndpoint"]?["videoId"]?.string
        #expect(try WatchNext(next: json).ratedVideoId?.rawValue == served)
    }

    @Test func dislikedOverlayParsesAsDislike() throws {
        let disliked = Self.editingLikeButton({ $0["likeStatus"] = .string("DISLIKE") }, in: try Fixture.json("next-radio"))
        #expect(try WatchNext(next: disliked).rating == .dislike)
    }

    @Test func overlayForAnotherVideoIsNotTaggedToTheTrack() throws {
        let other = Self.editingLikeButton({
            $0["likeStatus"] = .string("LIKE")
            $0["target"] = .object(["videoId": .string("someOtherVideo")])
        }, in: try Fixture.json("next-radio"))
        #expect(try WatchNext(next: other).rating == nil)
    }

    @Test func missingOverlayParsesAsNil() throws {
        let stripped = Self.editingLikeButton({ $0.removeValue(forKey: "likeStatus") }, in: try Fixture.json("next-radio"))
        #expect(try WatchNext(next: stripped).rating == nil)
    }
}
