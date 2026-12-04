import Foundation
import SquareOffCore

public extension LiveSquareOffAPI {
    func puzzleCatalog() async throws -> PuzzleCatalog {
        try await client.send("GET", "puzzles/catalog")
    }

    func puzzle(id: String) async throws -> Puzzle {
        try await client.send("GET", "puzzles/\(id)")
    }

    func dailyPuzzle(date: String) async throws -> DailyPuzzleResponse {
        try await client.send("GET", "puzzles/daily", query: [URLQueryItem(name: "date", value: date)])
    }

    func recordPuzzleAttempt(_ request: PuzzleAttemptRequest) async throws -> PuzzleAttemptResponse {
        try await client.send("POST", "puzzles/attempts", body: request)
    }

    func recordPuzzleAttempts(_ request: PuzzleAttemptBatchRequest) async throws -> PuzzleAttemptBatchResponse {
        try await client.send("POST", "puzzles/attempts/batch", body: request)
    }

    func puzzleProgress(date: String) async throws -> PuzzleProgress {
        try await client.send("GET", "puzzles/progress", query: [URLQueryItem(name: "date", value: date)])
    }
}
