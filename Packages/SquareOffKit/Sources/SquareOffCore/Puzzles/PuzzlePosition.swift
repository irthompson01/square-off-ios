import Foundation

public enum PuzzleError: Error, Equatable {
    /// Unknown schema version or goal, or nothing to solve.
    case unsupported
    /// A setup or solution move the rules refuse (occupied, off the board, unknown seat).
    case illegalMove(Cell)
}

public extension Puzzle {
    /// Blue (the solver) and Red, in the web client's puzzle colours.
    static let players = [
        PlayerState(id: Puzzle.solverSeat, name: "Blue", colorHex: "#4C8BF5"),
        PlayerState(id: Puzzle.opponentSeat, name: "Red", colorHex: "#DD5144"),
    ]

    /// The starting position: every `setup` placement replayed in order through the rules, with
    /// the mover taken from the placement. Never build the grid directly: the shapes already on
    /// it would have no owner and would score again on the next move.
    func startingGame() throws -> Game {
        var game = Game(boardSize: boardSize, players: Puzzle.players)
        for placement in setup {
            try game.puzzlePlace(placement.cell, by: placement.seat)
        }
        return game
    }

    /// The numbers the `expect` block must hold, derived by this engine.
    func deriveExpect() throws -> PuzzleExpect {
        var game = try startingGame()
        let blue = game.players[0], red = game.players[1]
        let setup = PuzzleExpect.Setup(
            scores: [blue.score, red.score],
            multipliers: [blue.multiplier, red.multiplier],
            shapes: [[blue.squares.count, blue.diamonds.count], [red.squares.count, red.diamonds.count]]
        )
        var steps: [PuzzleExpect.Step] = []
        for step in solution {
            guard let move = step.accept.first else { throw PuzzleError.unsupported }
            let result = try game.puzzlePlace(move, by: Puzzle.solverSeat)
            var replyGain: Int?
            if let reply = step.reply {
                replyGain = try game.puzzlePlace(reply, by: Puzzle.opponentSeat).scoreIncrease
            }
            steps.append(.init(scoreIncrease: result.scoreIncrease, multiplierAfter: result.multiplierAfter,
                               completed: result.newShapeCount, replyScoreIncrease: replyGain))
        }
        return PuzzleExpect(setup: setup, steps: steps)
    }
}

public extension Game {
    /// `place(at:by:)` with every refusal reported as `PuzzleError.illegalMove`.
    @discardableResult
    mutating func puzzlePlace(_ cell: Cell, by seat: Int) throws -> MoveResult {
        guard board.contains(cell) else { throw PuzzleError.illegalMove(cell) }
        do {
            return try place(at: cell, by: seat)
        } catch {
            throw PuzzleError.illegalMove(cell)
        }
    }

    /// What `seat` would score on each empty cell right now, in row-major order.
    func gains(for seat: Int) -> [(cell: Cell, gain: Int)] {
        guard let index = players.firstIndex(where: { $0.id == seat }) else { return [] }
        return board.emptyCells.map { ($0, preview(placing: $0, byPlayerAt: index).scoreIncrease) }
    }
}
