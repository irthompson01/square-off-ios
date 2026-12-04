import Foundation

/// One attempt at a puzzle, as a value: taps and scripted moves go in, the board, the feedback
/// line and the counters come out. A port of the web client's `puzzle-session.ts` reducer, with
/// the same behaviour and wording so both clients record the same attempt for the same play.
///
/// The owner decides when scripted moves happen: while `pending` is not empty it calls
/// `advance()` once per move, after a pause.
public struct PuzzleRun: Sendable, Equatable {
    public enum Status: Sendable, Equatable {
        /// The solver is to move.
        case awaiting
        /// A correct move was played; Red's scripted reply is coming.
        case replying
        /// A wrong move is being shown on the board.
        case refuting
        /// The wrong move has been shown. Only "Try again" or "Solution" go on.
        case wrong
        /// The answer was played; the rest of the game is being shown on the board.
        case finishing
        case solved
    }

    public struct Feedback: Sendable, Equatable {
        public enum Tone: Sendable, Equatable { case correct, wrong, info }

        public let tone: Tone
        public let text: String

        public init(_ tone: Tone, _ text: String) {
            self.tone = tone
            self.text = text
        }
    }

    public struct PendingMove: Sendable, Equatable {
        public let seat: Int
        public let cell: Cell
    }

    public enum Marker: Sendable, Equatable {
        /// Part of the 3×3 region that holds the answer.
        case hint
        /// An accepted cell, once the solution has been shown.
        case answer
    }

    public let puzzle: Puzzle
    public private(set) var game: Game
    public private(set) var stepIndex = 0
    public private(set) var status: Status = .awaiting
    public private(set) var pending: [PendingMove] = []
    public private(set) var feedback: Feedback?
    public private(set) var lastMove: MoveResult?
    public private(set) var mistakes = 0
    public private(set) var hintsUsed = 0
    /// The step a hint is showing for; one hint per step.
    public private(set) var hintStep: Int?
    public private(set) var solutionShown = false
    /// The first cell ever tapped, kept across retries.
    public private(set) var firstMove: Cell?
    public let startedAt: Date
    public private(set) var finishedAt: Date?

    /// Shown once the scripted line has played out: after a wrong move, or after the answer.
    private var verdict: Feedback?
    private let start: Game

    public init(puzzle: Puzzle, startedAt: Date = Date()) throws {
        guard puzzle.isPlayable else { throw PuzzleError.unsupported }
        self.puzzle = puzzle
        self.start = try puzzle.startingGame()
        self.game = start
        self.startedAt = startedAt
    }

    // MARK: Derived

    /// True once the result can be shown: solved, and any play-out of the rest of the game is over.
    public var isFinished: Bool { status == .solved }
    /// How the game ended after the answer of a puzzle with a solution line ("Blue wins by 4."), else nil.
    public var ending: String? {
        puzzle.solutionLine.map { PuzzleCopy.ending(finalDiff: $0.finalDiff) }
    }
    public var isHintShowing: Bool { status == .awaiting && hintStep == stepIndex && !solutionShown }
    public var stepCount: Int { puzzle.solution.count }

    /// Every shape on the board in formation order, setup included (drives the overlay).
    public var shapeHistory: [BoardShape] { game.moves.flatMap(\.newShapes) }

    /// Whose card is lit: Blue while a move is awaited, else whoever plays the next scripted move.
    public var activeSeat: Int? {
        switch status {
        case .awaiting: Puzzle.solverSeat
        case .replying, .refuting, .finishing: pending.first?.seat
        case .wrong, .solved: nil
        }
    }

    /// Tiles to mark: a 3×3 region that contains the answer while a hint is showing (placed from
    /// the puzzle id, so the answer is not always in the middle), or the accepted cells once the
    /// solution has been shown.
    public var markers: [Cell: Marker] {
        guard status == .awaiting else { return [:] }
        let step = puzzle.solution[stepIndex]
        if solutionShown {
            return Dictionary(step.accept.map { ($0, Marker.answer) }, uniquingKeysWith: { a, _ in a })
        }
        guard hintStep == stepIndex, let answer = step.accept.first else { return [:] }

        let size = game.board.size
        let span = min(3, size)
        let seed = Self.idSeed(puzzle.id) + stepIndex
        func clamp(_ value: Int) -> Int { max(0, min(size - span, value)) }
        let top = clamp(answer.row - seed % span)
        let left = clamp(answer.col - (seed / span) % span)

        var marked: [Cell: Marker] = [:]
        for row in top..<(top + span) {
            for col in left..<(left + span) where game.board[row, col] == nil {
                marked[Cell(row: row, col: col)] = .hint
            }
        }
        return marked
    }

    /// What to record once the answer has been played, else nil. Wrong moves and abandoned
    /// attempts are never recorded on their own. It is known as soon as the last move is down,
    /// so it is not lost when the player leaves while the rest of the game is still being shown
    /// (`finishing`), and the time taken does not include that.
    public var outcome: PuzzleOutcome? {
        guard status == .solved || status == .finishing, let finishedAt else { return nil }
        return PuzzleOutcome(
            solved: !solutionShown,
            mistakes: mistakes,
            hintsUsed: hintsUsed,
            solutionShown: solutionShown,
            durationMs: max(0, Int((finishedAt.timeIntervalSince(startedAt) * 1000).rounded())),
            firstMove: firstMove
        )
    }

    // MARK: Actions

    /// The solver taps a cell. Ignored unless a move is awaited and the cell is empty.
    @discardableResult
    public mutating func tap(_ cell: Cell, now: Date = Date()) -> MoveResult? {
        guard status == .awaiting, game.board.contains(cell), game.board[cell] == nil else { return nil }
        let step = puzzle.solution[stepIndex]
        guard let placed = place(cell, by: Puzzle.solverSeat) else { return nil }
        firstMove = firstMove ?? cell

        guard step.accept.contains(cell) else {
            refute(cell, gain: placed.result.scoreIncrease)
            return placed.result
        }
        hintStep = nil
        feedback = Feedback(.correct, "\(placed.summary).")
        if let reply = step.reply {
            status = .replying
            pending = [PendingMove(seat: Puzzle.opponentSeat, cell: reply)]
        } else if let ending = puzzle.solutionLine, !ending.line.isEmpty {
            // The attempt ends here; the stored line then plays the rest of the game.
            status = .finishing
            finishedAt = now
            pending = Self.scripted(ending.line)
            verdict = Feedback(.correct, PuzzleCopy.ending(finalDiff: ending.finalDiff))
            feedback = Feedback(.correct, "That is the move. Watch how it ends.")
        } else {
            status = .solved
            finishedAt = now
        }
        return placed.result
    }

    /// Plays the next scripted move (Red's reply, or one move of a line to the end of the game).
    @discardableResult
    public mutating func advance() -> MoveResult? {
        guard let move = pending.first else { return nil }
        guard let placed = place(move.cell, by: move.seat) else {
            // Content the rules refuse: stop the script instead of looping on it.
            pending = []
            if status == .finishing {
                // The answer was right and is recorded; only the play-out is cut short.
                status = .solved
                feedback = verdict
                verdict = nil
                return nil
            }
            status = .wrong
            feedback = verdict ?? Feedback(.wrong, "That is not the strongest move.")
            verdict = nil
            return nil
        }
        pending.removeFirst()
        guard pending.isEmpty else { return placed.result }

        if status == .replying {
            status = .awaiting
            stepIndex += 1
            feedback = Feedback(.info, "\(placed.summary). Your move.")
        } else {
            status = status == .finishing ? .solved : .wrong
            feedback = verdict
            verdict = nil
        }
        return placed.result
    }

    /// Marks the region that holds the answer. One hint per step.
    public mutating func hint() {
        guard status == .awaiting, hintStep != stepIndex else { return }
        hintsUsed += 1
        hintStep = stepIndex
    }

    /// Resets the board and marks every answer; the player still plays the moves. The attempt is
    /// then recorded as not solved.
    public mutating func reveal() {
        guard finishedAt == nil, !solutionShown else { return }
        resetBoard()
        solutionShown = true
    }

    public mutating func retry() {
        guard finishedAt == nil else { return }
        resetBoard()
    }

    // MARK: Internals

    private mutating func place(_ cell: Cell, by seat: Int) -> (result: MoveResult, summary: String)? {
        guard let mover = game.players.first(where: { $0.id == seat }),
              let result = try? game.puzzlePlace(cell, by: seat) else { return nil }
        lastMove = result
        return (result, PuzzleCopy.describe(result, mover: mover.name, previousMultiplier: mover.multiplier))
    }

    /// A wrong move has just been placed: decide what to show for it.
    private mutating func refute(_ cell: Cell, gain: Int) {
        mistakes += 1
        hintStep = nil
        guard let goal = puzzle.goal.kind else { return }

        if goal == .maxGain {
            status = .wrong
            feedback = Feedback(.wrong, gain > 0
                ? "That scores \(PuzzleCopy.points(gain)). Another cell scores more."
                : "That scores nothing. Look for a cell that completes a shape.")
            return
        }

        if goal.isExact {
            guard stepIndex == 0, let refutation = puzzle.refutations.first(where: { $0.move == cell }) else {
                status = .wrong
                feedback = Feedback(.wrong, "That is not the strongest move.")
                return
            }
            let outcome = PuzzleCopy.exactVerdict(goal: goal, finalDiff: refutation.finalDiff)
            guard !refutation.line.isEmpty else {
                status = .wrong
                feedback = Feedback(.wrong, outcome)
                return
            }
            status = .refuting
            pending = Self.scripted(refutation.line)
            verdict = Feedback(.wrong, outcome)
            feedback = Feedback(.wrong, "Not this one. Watch how it ends.")
            return
        }

        // best_net: show what Red takes next. Computed here, for display only: Red's
        // highest-scoring cell, the first one in row-major order.
        var reply: (cell: Cell, gain: Int)?
        for candidate in game.gains(for: Puzzle.opponentSeat) where candidate.gain > 0 {
            if reply == nil || candidate.gain > reply!.gain { reply = candidate }
        }
        guard let reply else {
            status = .wrong
            feedback = Feedback(.wrong, gain > 0
                ? "That scores \(PuzzleCopy.points(gain)), but a stronger move exists."
                : "Nothing comes of that. A stronger move exists.")
            return
        }
        let net = gain - reply.gain
        let outcome = net < 0 ? "you end \(PuzzleCopy.points(-net)) down"
            : net > 0 ? "you end only \(PuzzleCopy.points(net)) up"
            : "you end level"
        status = .refuting
        pending = [PendingMove(seat: Puzzle.opponentSeat, cell: reply.cell)]
        verdict = Feedback(.wrong, "Red scores \(PuzzleCopy.points(reply.gain)) in reply, so \(outcome). A better move exists.")
        feedback = Feedback(.wrong, "Not this one. Watch Red's answer.")
    }

    /// A stored line as scripted moves: Red plays first, then the sides alternate.
    private static func scripted(_ line: [Cell]) -> [PendingMove] {
        line.enumerated().map { index, cell in
            PendingMove(seat: index % 2 == 0 ? Puzzle.opponentSeat : Puzzle.solverSeat, cell: cell)
        }
    }

    /// Back to the starting position, keeping the counters of the attempt.
    private mutating func resetBoard() {
        game = start
        stepIndex = 0
        status = .awaiting
        pending = []
        verdict = nil
        feedback = nil
        lastMove = nil
        hintStep = nil
    }

    /// Stable small number from a puzzle id, so the hint region is the same every time and the
    /// same as on the web (`idSeed` in `puzzle-session.ts`).
    static func idSeed(_ id: String) -> Int {
        id.utf16.reduce(0) { ($0 * 31 + Int($1)) % 9973 }
    }
}

/// What a finished attempt reports to the server.
public struct PuzzleOutcome: Sendable, Equatable, Codable {
    /// False when the solution was shown before the last move.
    public let solved: Bool
    public let mistakes: Int
    public let hintsUsed: Int
    public let solutionShown: Bool
    public let durationMs: Int
    public let firstMove: Cell?

    public init(solved: Bool, mistakes: Int, hintsUsed: Int, solutionShown: Bool, durationMs: Int, firstMove: Cell?) {
        self.solved = solved
        self.mistakes = mistakes
        self.hintsUsed = hintsUsed
        self.solutionShown = solutionShown
        self.durationMs = durationMs
        self.firstMove = firstMove
    }
}
