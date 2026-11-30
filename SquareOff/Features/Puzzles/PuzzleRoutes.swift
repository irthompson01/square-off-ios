import Foundation
import SquareOffNet

/// A puzzle to present full screen.
enum PuzzleRoute: Hashable, Identifiable {
    case lesson(id: String)
    /// Nil means the player's local today.
    case daily(date: PuzzleDay?)

    var id: String {
        switch self {
        case .lesson(let id): "lesson:\(id)"
        case .daily(let date): "daily:\(date?.description ?? "today")"
        }
    }
}

/// Screens pushed on the Learn tab.
enum LearnRoute: Hashable {
    case rules
    case track(String)
}
