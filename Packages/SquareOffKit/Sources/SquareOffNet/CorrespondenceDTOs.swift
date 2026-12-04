import Foundation
import SquareOffCore

// Turn-based ("correspondence") games: one move at a time over days, between friends, with the
// server as the referee (web `correspondenceAPI.ts`). The game object carries the participants
// and the list of turns and no scores: a client rebuilds the board by replaying the turns.

public enum TurnBasedStatus: String, Codable, Sendable {
    case active
    /// The board is full.
    case finished
    case resigned
    /// The player to move ran out of time.
    case timeout
    /// Ended before both players had moved (or by a block): no result, no stats.
    case aborted
}

/// How a game ended. `winnerParticipantID` is nil for a draw and for an aborted game.
public struct TurnBasedResult: Codable, Sendable, Equatable {
    public let reason: String
    public let winnerParticipantID: Int?
    /// Only in list summaries.
    public let youWon: Bool?

    public init(reason: String, winnerParticipantID: Int?, youWon: Bool? = nil) {
        self.reason = reason
        self.winnerParticipantID = winnerParticipantID
        self.youWon = youWon
    }

    enum CodingKeys: String, CodingKey {
        case reason
        case winnerParticipantID = "winner_participant_id"
        case youWon = "you_won"
    }
}

/// `GET /correspondence/{id}`, and the answer to a move or a resignation.
public struct TurnBasedGame: Codable, Sendable, Equatable, Identifiable {
    public struct Participant: Codable, Sendable, Equatable, Identifiable {
        public let participantID: Int
        /// 1 moves first, 2 second. Also the number written into the board's cells.
        public let boardSlotID: Int
        /// The player's handle as it was when the game began.
        public let displayName: String
        public let color: String
        public let userID: String?

        public var id: Int { participantID }

        public init(participantID: Int, boardSlotID: Int, displayName: String, color: String, userID: String?) {
            self.participantID = participantID
            self.boardSlotID = boardSlotID
            self.displayName = displayName
            self.color = color
            self.userID = userID
        }

        enum CodingKeys: String, CodingKey {
            case participantID = "participant_id"
            case boardSlotID = "board_slot_id"
            case displayName = "display_name"
            case color
            case userID = "user_id"
        }
    }

    public struct Turn: Codable, Sendable, Equatable {
        public let turnNumber: Int
        public let boardSlotID: Int
        public let rowIndex: Int
        public let colIndex: Int

        public var cell: Cell { Cell(row: rowIndex, col: colIndex) }

        public init(turnNumber: Int, boardSlotID: Int, rowIndex: Int, colIndex: Int) {
            self.turnNumber = turnNumber
            self.boardSlotID = boardSlotID
            self.rowIndex = rowIndex
            self.colIndex = colIndex
        }

        enum CodingKeys: String, CodingKey {
            case turnNumber = "turn_number"
            case boardSlotID = "board_slot_id"
            case rowIndex = "row_index"
            case colIndex = "col_index"
        }
    }

    /// What the caller's own move did. Nil on a read, and on a repeated send of a move the
    /// server already has.
    public struct MoveInfo: Codable, Sendable, Equatable {
        public let scoreIncrease: Int
        public let multiplierIncrease: Int

        public init(scoreIncrease: Int, multiplierIncrease: Int) {
            self.scoreIncrease = scoreIncrease
            self.multiplierIncrease = multiplierIncrease
        }

        enum CodingKeys: String, CodingKey {
            case scoreIncrease = "score_increase"
            case multiplierIncrease = "multiplier_increase"
        }
    }

    public let gameID: Int
    public let status: String
    public let boardSize: Int
    public let secondsPerMove: Int
    /// Moves played so far.
    public let ply: Int
    public let yourParticipantID: Int
    /// Nil once the game is over.
    public let toMoveParticipantID: Int?
    public let deadlineAt: String?
    public let endedAt: String?
    public let result: TurnBasedResult?
    public let serverTime: String
    public let participants: [Participant]
    public let turns: [Turn]
    public let move: MoveInfo?

    public var id: Int { gameID }
    public var state: TurnBasedStatus? { TurnBasedStatus(rawValue: status) }
    public var isActive: Bool { status == TurnBasedStatus.active.rawValue }
    public var isYourMove: Bool { isActive && toMoveParticipantID == yourParticipantID }
    public var you: Participant? { participants.first { $0.participantID == yourParticipantID } }
    public var opponent: Participant? { participants.first { $0.participantID != yourParticipantID } }

    public init(gameID: Int, status: String, boardSize: Int, secondsPerMove: Int, ply: Int, yourParticipantID: Int,
                toMoveParticipantID: Int?, deadlineAt: String?, endedAt: String? = nil, result: TurnBasedResult? = nil,
                serverTime: String = "", participants: [Participant], turns: [Turn], move: MoveInfo? = nil) {
        self.gameID = gameID
        self.status = status
        self.boardSize = boardSize
        self.secondsPerMove = secondsPerMove
        self.ply = ply
        self.yourParticipantID = yourParticipantID
        self.toMoveParticipantID = toMoveParticipantID
        self.deadlineAt = deadlineAt
        self.endedAt = endedAt
        self.result = result
        self.serverTime = serverTime
        self.participants = participants
        self.turns = turns
        self.move = move
    }

    enum CodingKeys: String, CodingKey {
        case gameID = "game_id"
        case status
        case boardSize = "board_size"
        case secondsPerMove = "seconds_per_move"
        case ply
        case yourParticipantID = "your_participant_id"
        case toMoveParticipantID = "to_move_participant_id"
        case deadlineAt = "deadline_at"
        case endedAt = "ended_at"
        case result
        case serverTime = "server_time"
        case participants, turns, move
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        gameID = try c.decode(Int.self, forKey: .gameID)
        status = try c.decode(String.self, forKey: .status)
        boardSize = try c.decode(Int.self, forKey: .boardSize)
        secondsPerMove = try c.decodeIfPresent(Int.self, forKey: .secondsPerMove) ?? 0
        ply = try c.decodeIfPresent(Int.self, forKey: .ply) ?? 0
        yourParticipantID = try c.decode(Int.self, forKey: .yourParticipantID)
        toMoveParticipantID = try c.decodeIfPresent(Int.self, forKey: .toMoveParticipantID)
        deadlineAt = try c.decodeIfPresent(String.self, forKey: .deadlineAt)
        endedAt = try c.decodeIfPresent(String.self, forKey: .endedAt)
        result = try c.decodeIfPresent(TurnBasedResult.self, forKey: .result)
        serverTime = try c.decodeIfPresent(String.self, forKey: .serverTime) ?? ""
        participants = try c.decode([Participant].self, forKey: .participants)
        turns = try c.decodeIfPresent([Turn].self, forKey: .turns) ?? []
        move = try c.decodeIfPresent(MoveInfo.self, forKey: .move)
    }

    /// The board, scores and shapes, rebuilt by replaying every turn through the rules with the
    /// mover taken from the turn. The game object has no scores of its own, and a board filled
    /// in directly would award every existing shape again on the next move.
    public func replay() throws -> Game {
        let seats = participants.sorted { $0.boardSlotID < $1.boardSlotID }
        guard seats.count == 2, Set(seats.map(\.boardSlotID)).count == 2,
              seats.allSatisfy({ (1...4).contains($0.boardSlotID) }), boardSize >= 2 else { throw MoveError.outOfBounds }
        var game = Game(boardSize: boardSize, players: seats.map {
            PlayerState(id: $0.boardSlotID, name: $0.displayName, colorHex: $0.color, serverPlayerID: $0.userID,
                        participantID: $0.participantID)
        })
        for turn in turns.sorted(by: { $0.turnNumber < $1.turnNumber }) {
            guard game.board.contains(turn.cell) else { throw MoveError.outOfBounds }
            try game.place(at: turn.cell, by: turn.boardSlotID)
        }
        return game
    }
}

/// One row of `GET /correspondence`.
public struct TurnBasedGameSummary: Codable, Sendable, Equatable, Identifiable {
    public let gameID: Int
    public let status: String
    public let boardSize: Int
    public let secondsPerMove: Int
    public let ply: Int
    public let yourMove: Bool
    public let deadlineAt: String?
    public let endedAt: String?
    public let startedAt: String?
    public let result: TurnBasedResult?
    public let yourParticipantID: Int
    public let opponent: PlayerSummary

    public var id: Int { gameID }
    public var isActive: Bool { status == TurnBasedStatus.active.rawValue }

    public init(gameID: Int, status: String, boardSize: Int, secondsPerMove: Int, ply: Int, yourMove: Bool, deadlineAt: String?,
                endedAt: String? = nil, startedAt: String? = nil, result: TurnBasedResult? = nil, yourParticipantID: Int,
                opponent: PlayerSummary) {
        self.gameID = gameID
        self.status = status
        self.boardSize = boardSize
        self.secondsPerMove = secondsPerMove
        self.ply = ply
        self.yourMove = yourMove
        self.deadlineAt = deadlineAt
        self.endedAt = endedAt
        self.startedAt = startedAt
        self.result = result
        self.yourParticipantID = yourParticipantID
        self.opponent = opponent
    }

    enum CodingKeys: String, CodingKey {
        case gameID = "game_id"
        case status
        case boardSize = "board_size"
        case secondsPerMove = "seconds_per_move"
        case ply
        case yourMove = "your_move"
        case deadlineAt = "deadline_at"
        case endedAt = "ended_at"
        case startedAt = "started_at"
        case result
        case yourParticipantID = "your_participant_id"
        case opponent
    }
}

struct TurnBasedGamesPage: Codable, Sendable {
    let games: [TurnBasedGameSummary]
}

struct TurnBasedMoveRequest: Codable, Sendable {
    let row: Int
    let col: Int
    /// The number of moves the client has seen; the server refuses a move made on an old position.
    let ply: Int
}

/// `PUT /devices`: this device's push token for the signed-in account.
public struct DeviceRegistration: Codable, Sendable, Equatable {
    public enum Environment: String, Codable, Sendable {
        /// Tokens from a development build.
        case sandbox
        case production
    }

    public let platform: String
    public let token: String
    public let environment: Environment

    public init(token: String, environment: Environment) {
        self.platform = "ios"
        self.token = token
        self.environment = environment
    }
}

/// The paces and boards a turn-based game may use.
public enum TurnBasedOptions {
    public static let boardSizes = [6, 7, 8]
    public static let defaultBoardSize = 6
    /// Seconds per move: one, three or seven days.
    public static let paces = [86_400, 259_200, 604_800]
    public static let defaultPace = 259_200

    /// "1 day per move", "3 days per move".
    public static func paceLabel(_ seconds: Int) -> String {
        let days = max(1, seconds / 86_400)
        return "\(days) day\(days == 1 ? "" : "s") per move"
    }
}
