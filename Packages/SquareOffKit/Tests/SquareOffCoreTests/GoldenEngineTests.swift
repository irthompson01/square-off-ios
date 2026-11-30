import Foundation
import Testing
@testable import SquareOffCore

/// Full games recorded from the server's Python engine (`engine_golden/*.json` in the web repo,
/// copied by `scripts/sync-puzzles.sh`). The Rust, TypeScript and Python engines replay the same
/// files, so a pass here means the Swift rules agree with all of them, ply for ply.
@Suite("Golden engine fixtures")
struct GoldenEngineTests {
    private struct File: Decodable {
        let size: Int?
        let games: [Recorded]
    }

    private struct Recorded: Decodable {
        let size: Int?
        let plies: [Ply]
        let final: [String: Final]
    }

    private struct Ply: Decodable {
        let player: Int
        let row: Int
        let col: Int
        let scoreIncrease: Int
        let currentScore: Int
        let currentMultiplier: Int
        let newSquares: Int
        let newDiamonds: Int

        enum CodingKeys: String, CodingKey {
            case player, row, col
            case scoreIncrease = "score_increase"
            case currentScore = "current_score"
            case currentMultiplier = "current_multiplier"
            case newSquares = "num_new_squares"
            case newDiamonds = "num_new_diamonds"
        }
    }

    private struct Final: Decodable {
        let score: Int
        let squares: Int
        let diamonds: Int
    }

    static let files = ["4x4", "5x5", "6x6", "7x7", "8x8", "9x9", "10x10", "11x11", "12x12", "handmade"]

    @Test(arguments: files)
    func replaysEveryPly(_ name: String) throws {
        let url = try #require(Bundle.module.url(forResource: name, withExtension: "json", subdirectory: "Fixtures/engine_golden"))
        let file = try JSONDecoder().decode(File.self, from: Data(contentsOf: url))
        #expect(!file.games.isEmpty)

        for (index, recorded) in file.games.enumerated() {
            let size = try #require(recorded.size ?? file.size)
            let seats = recorded.final.keys.compactMap(Int.init).sorted()
            var game = Game(boardSize: size, players: seats.map { PlayerState(id: $0, name: "P\($0)", colorHex: "#FFFFFF") })

            for (number, ply) in recorded.plies.enumerated() {
                let result = try game.place(at: Cell(row: ply.row, col: ply.col), by: ply.player)
                let where_ = Comment(rawValue: "\(name) game \(index) ply \(number)")
                // `multiplier_increase` is left out on purpose: the engines report a reset differently.
                #expect(result.scoreIncrease == ply.scoreIncrease, where_)
                #expect(result.scoreAfter == ply.currentScore, where_)
                #expect(result.multiplierAfter == ply.currentMultiplier, where_)
                #expect(result.newSquares.count == ply.newSquares, where_)
                #expect(result.newDiamonds.count == ply.newDiamonds, where_)
            }

            for player in game.players {
                let final = try #require(recorded.final[String(player.id)])
                #expect(player.score == final.score, "\(name) game \(index)")
                #expect(player.squares.count == final.squares, "\(name) game \(index)")
                #expect(player.diamonds.count == final.diamonds, "\(name) game \(index)")
            }
        }
    }
}
