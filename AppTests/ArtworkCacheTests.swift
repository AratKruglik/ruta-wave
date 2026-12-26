import AppKit
import Testing

@MainActor
struct ArtworkCacheTests {
    private func makeImageFile() throws -> URL {
        let rep = try #require(
            NSBitmapImageRep(
                bitmapDataPlanes: nil, pixelsWide: 8, pixelsHigh: 8, bitsPerSample: 8, samplesPerPixel: 4,
                hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0))
        let data = try #require(rep.representation(using: .png, properties: [:]))
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("\(UUID().uuidString).png")
        try data.write(to: url)
        return url
    }

    @Test func missBeforeLoadHitAfterAtSamePixelSize() async throws {
        let url = try makeImageFile()
        defer { try? FileManager.default.removeItem(at: url) }
        #expect(ArtworkCache.shared.cachedImage(for: url, pixelSize: 640) == nil)
        let loaded = await ArtworkCache.shared.image(for: url, pixelSize: 640)
        #expect(loaded != nil)
        #expect(ArtworkCache.shared.cachedImage(for: url, pixelSize: 640) === loaded)
    }

    @Test func differentPixelSizeIsSeparateEntry() async throws {
        let url = try makeImageFile()
        defer { try? FileManager.default.removeItem(at: url) }
        _ = await ArtworkCache.shared.image(for: url, pixelSize: 640)
        #expect(ArtworkCache.shared.cachedImage(for: url, pixelSize: 96) == nil)
    }

    @Test func unreachableURLYieldsNilAndCachesNothing() async {
        let url = URL(fileURLWithPath: "/nonexistent/\(UUID().uuidString).png")
        #expect(await ArtworkCache.shared.image(for: url, pixelSize: 64) == nil)
        #expect(ArtworkCache.shared.cachedImage(for: url, pixelSize: 64) == nil)
    }
}
