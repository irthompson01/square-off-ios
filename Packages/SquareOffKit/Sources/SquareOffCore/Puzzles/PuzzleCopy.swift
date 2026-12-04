import Foundation

/// Words for puzzles, shared with the web client (`puzzle-meta.tsx`, `puzzle-session.ts`,
/// `board-playback.ts`, `share-result.tsx`) so both say the same thing.
public enum PuzzleCopy {
    public static func goalLabel(_ goal: PuzzleGoal) -> String {
        switch goal.kind {
        case .maxGain: "Score the most this move"
        case .bestNet: goal.plies == 3 ? "Best move, three moves deep" : "Best move, counting Red's reply"
        case .win: "Win the game"
        case .maxMargin: "Win by the most"
        case .draw: "Save the draw"
        case nil: "Puzzle"
        }
    }

    public static func themeLabel(_ theme: String) -> String {
        switch theme {
        case "complete_shape": "Complete a shape"
        case "score_most": "Score the most"
        case "combo": "Combo"
        case "block": "Block"
        case "safe_move": "Safe move"
        case "double_threat": "Double threat"
        case "keep_chain": "Keep the chain"
        case "endgame": "Endgame"
        default: theme.replacingOccurrences(of: "_", with: " ").capitalizedFirst
        }
    }

    public static func points(_ count: Int) -> String {
        count == 1 ? "1 point" : "\(count) points"
    }

    /// "Solved first try", "Solved in 3 tries" or "Solution shown".
    public static func resultTitle(mistakes: Int, solutionShown: Bool) -> String {
        if solutionShown { return "Solution shown" }
        return mistakes == 0 ? "Solved first try" : "Solved in \(mistakes + 1) tries"
    }

    /// The daily result as shared text: number, tries and streak, never the answer.
    public static func shareText(number: Int, mistakes: Int, streak: Int?, url: String) -> String {
        let tries = mistakes == 0 ? "Solved first try" : "Solved in \(mistakes + 1) tries"
        let run = (streak ?? 0) > 1 ? " · \(streak ?? 0)-day streak" : ""
        return "Square Off Daily #\(number)\n\(tries)\(run)\n\(url)"
    }

    /// One sentence for a move: what was completed and what it scored.
    public static func describe(_ result: MoveResult, mover: String, previousMultiplier: Int) -> String {
        let shapes = result.newShapes
        switch shapes.count {
        case 0:
            return previousMultiplier > 1
                ? "\(mover) forms no shape, so the multiplier resets to ×1"
                : "\(mover) places a tile"
        case 1:
            return "\(mover) completes a \(describe(shapes[0])): +\(result.scoreIncrease)"
        default:
            let parts = shapes.map { "a \(describe($0))" }
            let points = shapes.map { String($0.points) }.joined(separator: " + ")
            return "\(mover) completes \(joinWithAnd(parts)) at once: (\(points)) × \(result.multiplierAfter) = \(result.scoreIncrease)"
        }
    }

    /// What a wrong first move leads to in a `win`, `max_margin` or `draw` puzzle.
    static func exactVerdict(goal: PuzzleGoalKind, finalDiff: Int) -> String {
        if finalDiff < 0 {
            return goal == .draw
                ? "Red wins by \(-finalDiff). One move holds the draw."
                : "Red wins by \(-finalDiff)."
        }
        if finalDiff == 0 { return "That only ends level on points." }
        return goal == .maxMargin
            ? "That wins by \(finalDiff). A bigger win is possible."
            : "That wins by \(finalDiff), but it is not the move asked for."
    }

    /// How the game ended once the line after the answer has been played.
    public static func ending(finalDiff: Int) -> String {
        if finalDiff > 0 { return "Blue wins by \(finalDiff)." }
        if finalDiff < 0 { return "Red wins by \(-finalDiff)." }
        return "The game ends level: a draw."
    }

    static func describe(_ shape: BoardShape) -> String {
        "\(shape.size)×\(shape.size) \(shape.kind.rawValue)"
    }

    static func joinWithAnd(_ items: [String]) -> String {
        guard items.count > 1, let last = items.last else { return items.joined() }
        return "\(items.dropLast().joined(separator: ", ")) and \(last)"
    }
}

private extension String {
    var capitalizedFirst: String {
        guard let first else { return self }
        return first.uppercased() + dropFirst()
    }
}
