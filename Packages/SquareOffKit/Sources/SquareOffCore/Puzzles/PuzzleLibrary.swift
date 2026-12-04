import Foundation

/// The lesson packs shipped with the app, copied from the web repo by `scripts/sync-puzzles.sh`.
/// Lessons work offline from these; the daily puzzle is never bundled.
public struct PuzzleLibrary: Sendable {
    /// Lesson tracks in display order (pack file-name order).
    public let tracks: [PuzzlePack]
    /// The web commit the packs were copied from.
    public let sourceCommit: String
    private let byID: [String: Puzzle]

    public init(tracks: [PuzzlePack], sourceCommit: String = "") {
        self.tracks = tracks
        self.sourceCommit = sourceCommit
        self.byID = Dictionary(tracks.flatMap(\.puzzles).map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
    }

    public var puzzles: [Puzzle] { tracks.flatMap(\.puzzles) }

    public func puzzle(id: String) -> Puzzle? { byID[id] }

    public func track(id: String) -> PuzzlePack? { tracks.first { $0.packID == id } }

    /// The first track that lists the puzzle.
    public func track(containing puzzleID: String) -> PuzzlePack? {
        tracks.first { pack in pack.puzzles.contains { $0.id == puzzleID } }
    }

    /// The packs in the app bundle. Empty only if the resources are missing, which the tests catch.
    public static let bundled: PuzzleLibrary = {
        (try? load(from: Bundle.module)) ?? PuzzleLibrary(tracks: [])
    }()

    private struct Manifest: Decodable {
        let sourceCommit: String
        let packs: [String]

        enum CodingKeys: String, CodingKey {
            case sourceCommit = "source_commit"
            case packs
        }
    }

    static func load(from bundle: Bundle) throws -> PuzzleLibrary {
        guard let folder = bundle.url(forResource: "Puzzles", withExtension: nil) else {
            throw CocoaError(.fileNoSuchFile)
        }
        let decoder = JSONDecoder()
        let manifest = try decoder.decode(Manifest.self, from: Data(contentsOf: folder.appendingPathComponent("manifest.json")))
        let packs = try manifest.packs.map { name in
            try decoder.decode(PuzzlePack.self, from: Data(contentsOf: folder.appendingPathComponent(name)))
        }
        return PuzzleLibrary(tracks: packs.filter { $0.kind == "lesson" }, sourceCommit: manifest.sourceCommit)
    }
}
