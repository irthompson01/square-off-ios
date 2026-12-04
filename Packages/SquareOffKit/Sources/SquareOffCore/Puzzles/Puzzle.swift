import Foundation

/// One puzzle, schema version 1. The shared format is the web repo's `docs/PUZZLES.md`:
/// 0-based `[row, col]` cells, slot 1 is Blue (the solver, always to move), slot 2 is Red.
///
/// A puzzle with a schema version this build does not know decodes to a stub with
/// `isPlayable == false` instead of failing, so one new puzzle cannot break a whole answer.
public struct Puzzle: Sendable, Hashable, Identifiable, Codable {
    public static let schemaVersion = 1
    public static let solverSeat = 1
    public static let opponentSeat = 2

    public let schemaVersion: Int
    public let id: String
    public let revision: Int
    public let boardSize: Int
    public let setup: [PuzzlePlacement]
    public let toMove: Int
    public let goal: PuzzleGoal
    public let solution: [PuzzleStep]
    public let refutations: [PuzzleRefutation]
    /// The rest of the game after the answer, for an endgame. Absent from older content.
    public let solutionLine: PuzzleSolutionLine?
    /// Raw theme name; `PuzzleCopy.themeLabel` turns it into words.
    public let theme: String
    public let difficulty: Int
    public let text: PuzzleText
    public let expect: PuzzleExpect?

    public init(schemaVersion: Int = Puzzle.schemaVersion, id: String, revision: Int = 1, boardSize: Int,
                setup: [PuzzlePlacement], toMove: Int = Puzzle.solverSeat, goal: PuzzleGoal, solution: [PuzzleStep],
                refutations: [PuzzleRefutation] = [], solutionLine: PuzzleSolutionLine? = nil, theme: String,
                difficulty: Int, text: PuzzleText, expect: PuzzleExpect? = nil) {
        self.schemaVersion = schemaVersion
        self.id = id
        self.revision = revision
        self.boardSize = boardSize
        self.setup = setup
        self.toMove = toMove
        self.goal = goal
        self.solution = solution
        self.refutations = refutations
        self.solutionLine = solutionLine
        self.theme = theme
        self.difficulty = difficulty
        self.text = text
        self.expect = expect
    }

    /// False for a puzzle this build cannot run: an unknown schema version or goal, or no solution.
    public var isPlayable: Bool {
        schemaVersion == Puzzle.schemaVersion && goal.kind != nil && toMove == Puzzle.solverSeat
            && !solution.isEmpty && solution.allSatisfy { !$0.accept.isEmpty }
    }

    enum CodingKeys: String, CodingKey {
        case schemaVersion = "schema_version"
        case id, revision
        case boardSize = "board_size"
        case setup
        case toMove = "to_move"
        case goal, solution, refutations
        case solutionLine = "solution_line"
        case theme, difficulty, text, expect
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        schemaVersion = try c.decode(Int.self, forKey: .schemaVersion)
        id = try c.decode(String.self, forKey: .id)
        guard schemaVersion == Puzzle.schemaVersion else {
            // A future format: keep the identity, promise nothing else.
            revision = (try? c.decode(Int.self, forKey: .revision)) ?? 1
            boardSize = (try? c.decode(Int.self, forKey: .boardSize)) ?? 4
            setup = []
            toMove = Puzzle.solverSeat
            goal = PuzzleGoal(type: "unknown")
            solution = []
            refutations = []
            solutionLine = nil
            theme = ""
            difficulty = 1
            text = (try? c.decode(PuzzleText.self, forKey: .text)) ?? PuzzleText(title: "", prompt: "", hint: "", explanation: "")
            expect = nil
            return
        }
        revision = try c.decode(Int.self, forKey: .revision)
        boardSize = try c.decode(Int.self, forKey: .boardSize)
        setup = try c.decode([PuzzlePlacement].self, forKey: .setup)
        toMove = try c.decode(Int.self, forKey: .toMove)
        goal = try c.decode(PuzzleGoal.self, forKey: .goal)
        solution = try c.decode([PuzzleStep].self, forKey: .solution)
        refutations = try c.decodeIfPresent([PuzzleRefutation].self, forKey: .refutations) ?? []
        solutionLine = try c.decodeIfPresent(PuzzleSolutionLine.self, forKey: .solutionLine)
        theme = try c.decode(String.self, forKey: .theme)
        difficulty = try c.decode(Int.self, forKey: .difficulty)
        text = try c.decode(PuzzleText.self, forKey: .text)
        expect = try c.decodeIfPresent(PuzzleExpect.self, forKey: .expect)
    }

    public func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(schemaVersion, forKey: .schemaVersion)
        try c.encode(id, forKey: .id)
        try c.encode(revision, forKey: .revision)
        try c.encode(boardSize, forKey: .boardSize)
        try c.encode(setup, forKey: .setup)
        try c.encode(toMove, forKey: .toMove)
        try c.encode(goal, forKey: .goal)
        try c.encode(solution, forKey: .solution)
        if !refutations.isEmpty { try c.encode(refutations, forKey: .refutations) }
        try c.encodeIfPresent(solutionLine, forKey: .solutionLine)
        try c.encode(theme, forKey: .theme)
        try c.encode(difficulty, forKey: .difficulty)
        try c.encode(text, forKey: .text)
        try c.encodeIfPresent(expect, forKey: .expect)
    }
}

/// One setup tile: `[slot, row, col]` on the wire.
public struct PuzzlePlacement: Sendable, Hashable, Codable {
    public let seat: Int
    public let cell: Cell

    public init(seat: Int, cell: Cell) {
        self.seat = seat
        self.cell = cell
    }

    public init(from decoder: Decoder) throws {
        let values = try decoder.singleValueContainer().decode([Int].self)
        guard values.count == 3 else {
            throw DecodingError.dataCorrupted(.init(codingPath: decoder.codingPath, debugDescription: "A placement is [slot, row, col]"))
        }
        seat = values[0]
        cell = Cell(row: values[1], col: values[2])
    }

    public func encode(to encoder: Encoder) throws {
        var c = encoder.singleValueContainer()
        try c.encode([seat, cell.row, cell.col])
    }
}

public enum PuzzleGoalKind: String, Sendable, CaseIterable {
    case maxGain = "max_gain"
    case bestNet = "best_net"
    case win
    case draw
    case maxMargin = "max_margin"

    /// Solved to the end of the game; a wrong first move has a refutation line.
    public var isExact: Bool {
        switch self {
        case .win, .draw, .maxMargin: true
        case .maxGain, .bestNet: false
        }
    }
}

public struct PuzzleGoal: Sendable, Hashable, Codable {
    /// Raw goal name, kept so an unknown goal survives a round trip.
    public let type: String
    public let plies: Int?

    public init(type: String, plies: Int? = nil) {
        self.type = type
        self.plies = plies
    }

    public init(_ kind: PuzzleGoalKind, plies: Int? = nil) {
        self.init(type: kind.rawValue, plies: plies)
    }

    /// Nil for a goal this build does not know: the puzzle is skipped.
    public var kind: PuzzleGoalKind? { PuzzleGoalKind(rawValue: type) }
}

public struct PuzzleStep: Sendable, Hashable, Codable {
    public let accept: [Cell]
    /// Red's scripted answer; absent on the final step.
    public let reply: Cell?

    public init(accept: [Cell], reply: Cell? = nil) {
        self.accept = accept
        self.reply = reply
    }

    enum CodingKeys: String, CodingKey { case accept, reply }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        accept = try c.decode([WireCell].self, forKey: .accept).map(\.cell)
        reply = try c.decodeIfPresent(WireCell.self, forKey: .reply)?.cell
    }

    public func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(accept.map(WireCell.init), forKey: .accept)
        try c.encodeIfPresent(reply.map(WireCell.init), forKey: .reply)
    }
}

/// What a wrong first move leads to with best play, for `win`, `draw` and `max_margin`.
public struct PuzzleRefutation: Sendable, Hashable, Codable {
    public let move: Cell
    /// Optimal play from Red's reply to the last cell, alternating Red, Blue, Red…
    public let line: [Cell]
    /// The solver's final score minus Red's.
    public let finalDiff: Int

    public init(move: Cell, line: [Cell], finalDiff: Int) {
        self.move = move
        self.line = line
        self.finalDiff = finalDiff
    }

    enum CodingKeys: String, CodingKey {
        case move, line
        case finalDiff = "final_diff"
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        move = try c.decode(WireCell.self, forKey: .move).cell
        line = try c.decode([WireCell].self, forKey: .line).map(\.cell)
        finalDiff = try c.decode(Int.self, forKey: .finalDiff)
    }

    public func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(WireCell(move), forKey: .move)
        try c.encode(line.map(WireCell.init), forKey: .line)
        try c.encode(finalDiff, forKey: .finalDiff)
    }
}

/// The rest of the game after the answer of a `win`, `draw` or `max_margin` puzzle with one answer.
public struct PuzzleSolutionLine: Sendable, Hashable, Codable {
    /// Optimal play from Red's reply to the last cell, alternating Red, Blue, Red…
    public let line: [Cell]
    /// The solver's final score minus Red's: above 0 for a win, 0 for a saved draw.
    public let finalDiff: Int

    public init(line: [Cell], finalDiff: Int) {
        self.line = line
        self.finalDiff = finalDiff
    }

    enum CodingKeys: String, CodingKey {
        case line
        case finalDiff = "final_diff"
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        line = try c.decode([WireCell].self, forKey: .line).map(\.cell)
        finalDiff = try c.decode(Int.self, forKey: .finalDiff)
    }

    public func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(line.map(WireCell.init), forKey: .line)
        try c.encode(finalDiff, forKey: .finalDiff)
    }
}

public struct PuzzleText: Sendable, Hashable, Codable {
    public let title: String
    public let prompt: String
    public let hint: String
    public let explanation: String

    public init(title: String, prompt: String, hint: String, explanation: String) {
        self.title = title
        self.prompt = prompt
        self.hint = hint
        self.explanation = explanation
    }
}

/// The cross-engine golden numbers: what every client must derive from `setup` and `solution`.
public struct PuzzleExpect: Sendable, Hashable, Codable {
    public struct Setup: Sendable, Hashable, Codable {
        public let scores: [Int]
        public let multipliers: [Int]
        /// `[squares, diamonds]` per player.
        public let shapes: [[Int]]

        public init(scores: [Int], multipliers: [Int], shapes: [[Int]]) {
            self.scores = scores
            self.multipliers = multipliers
            self.shapes = shapes
        }
    }

    public struct Step: Sendable, Hashable, Codable {
        public let scoreIncrease: Int
        public let multiplierAfter: Int
        /// New squares plus new diamonds.
        public let completed: Int
        public let replyScoreIncrease: Int?

        public init(scoreIncrease: Int, multiplierAfter: Int, completed: Int, replyScoreIncrease: Int? = nil) {
            self.scoreIncrease = scoreIncrease
            self.multiplierAfter = multiplierAfter
            self.completed = completed
            self.replyScoreIncrease = replyScoreIncrease
        }

        enum CodingKeys: String, CodingKey {
            case scoreIncrease = "score_increase"
            case multiplierAfter = "multiplier_after"
            case completed
            case replyScoreIncrease = "reply_score_increase"
        }
    }

    public let setup: Setup
    public let steps: [Step]

    public init(setup: Setup, steps: [Step]) {
        self.setup = setup
        self.steps = steps
    }
}

/// A lesson track (`kind == "lesson"`, `packID` is the track id) or the daily pool.
public struct PuzzlePack: Sendable, Hashable, Codable, Identifiable {
    public let schemaVersion: Int
    public let packID: String
    public let kind: String
    public let title: String
    public let description: String?
    public let contentVersion: Int
    public let puzzles: [Puzzle]

    public var id: String { packID }

    public init(schemaVersion: Int = Puzzle.schemaVersion, packID: String, kind: String = "lesson", title: String,
                description: String? = nil, contentVersion: Int = 1, puzzles: [Puzzle]) {
        self.schemaVersion = schemaVersion
        self.packID = packID
        self.kind = kind
        self.title = title
        self.description = description
        self.contentVersion = contentVersion
        self.puzzles = puzzles
    }

    enum CodingKeys: String, CodingKey {
        case schemaVersion = "schema_version"
        case packID = "pack_id"
        case kind, title, description
        case contentVersion = "content_version"
        case puzzles
    }
}

/// `[row, col]` on the wire.
struct WireCell: Codable {
    let cell: Cell

    init(_ cell: Cell) { self.cell = cell }

    init(from decoder: Decoder) throws {
        let values = try decoder.singleValueContainer().decode([Int].self)
        guard values.count == 2 else {
            throw DecodingError.dataCorrupted(.init(codingPath: decoder.codingPath, debugDescription: "A cell is [row, col]"))
        }
        cell = Cell(row: values[0], col: values[1])
    }

    func encode(to encoder: Encoder) throws {
        var c = encoder.singleValueContainer()
        try c.encode([cell.row, cell.col])
    }
}
