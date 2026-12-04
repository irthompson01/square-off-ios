import Foundation
import Testing
@testable import SquareOffCore

private let library = PuzzleLibrary.bundled

private func puzzle(_ id: String) throws -> Puzzle {
    try #require(library.puzzle(id: id), "bundled puzzle \(id)")
}

/// Plays every pending scripted move.
private func runScript(_ run: inout PuzzleRun) {
    var guardCount = 0
    while !run.pending.isEmpty, guardCount < 200 {
        run.advance()
        guardCount += 1
    }
}

@Suite("Bundled puzzle packs")
struct PuzzleLibraryTests {
    @Test func shipsTheThreeLessonTracksInOrder() {
        #expect(library.tracks.map(\.packID) == ["basics", "tactics", "endgames"])
        #expect(library.tracks.map(\.puzzles.count) == [30, 40, 10])
        #expect(library.tracks.allSatisfy { $0.kind == "lesson" })
        #expect(library.sourceCommit.count == 7)
    }

    @Test func idsAreUniqueAndEveryPuzzleIsPlayable() {
        let ids = library.puzzles.map(\.id)
        #expect(Set(ids).count == ids.count)
        #expect(library.puzzles.allSatisfy { $0.isPlayable })
        #expect(library.puzzles.allSatisfy { $0.toMove == Puzzle.solverSeat })
    }

    @Test func neverShipsADailyPuzzle() {
        // The daily comes from the server; bundling the pool would ship every future answer.
        #expect(library.puzzles.allSatisfy { !$0.id.hasPrefix("daily-") })
    }

    @Test func coversEveryShippedGoal() {
        let goals = Set(library.puzzles.compactMap(\.goal.kind))
        #expect(goals == [.maxGain, .bestNet, .win, .draw])
    }
}

@Suite("Puzzle engine parity")
struct PuzzleParityTests {
    /// Rule 3 of the format: the state this engine derives equals `expect`, as it does in the
    /// Python, Rust and TypeScript engines.
    @Test(arguments: PuzzleLibrary.bundled.puzzles.map(\.id))
    func derivedStateEqualsExpect(_ id: String) throws {
        let puzzle = try puzzle(id)
        let expect = try #require(puzzle.expect)
        let derived = try puzzle.deriveExpect()
        #expect(derived == expect)
    }

    @Test func maxGainAnswersAreExactlyTheBestCells() throws {
        for puzzle in library.puzzles where puzzle.goal.kind == .maxGain {
            let gains = try puzzle.startingGame().gains(for: Puzzle.solverSeat)
            let best = try #require(gains.map(\.gain).max())
            let bestCells = Set(gains.filter { $0.gain == best }.map(\.cell))
            #expect(bestCells == Set(puzzle.solution[0].accept), "\(puzzle.id)")
            #expect(best == puzzle.expect?.steps[0].scoreIncrease, "\(puzzle.id)")
        }
    }

    @Test func everyRefutationEndsAtItsFinalDifference() throws {
        var checked = 0
        for puzzle in library.puzzles where puzzle.goal.kind?.isExact == true {
            #expect(!puzzle.refutations.isEmpty, "\(puzzle.id)")
            for refutation in puzzle.refutations {
                var game = try puzzle.startingGame()
                for (index, cell) in ([refutation.move] + refutation.line).enumerated() {
                    try game.puzzlePlace(cell, by: index % 2 == 0 ? Puzzle.solverSeat : Puzzle.opponentSeat)
                }
                #expect(game.isOver, "\(puzzle.id)")
                #expect(game.players[0].score - game.players[1].score == refutation.finalDiff, "\(puzzle.id)")
                #expect(refutation.finalDiff < 0, "\(puzzle.id): a wrong move loses")
                checked += 1
            }
        }
        #expect(checked > 20)
    }

    /// After the answer of an endgame the stored line fills the board and ends at its difference:
    /// ahead for `win`, level for `draw`.
    @Test func everySolutionLineEndsAtItsFinalDifference() throws {
        var checked = 0
        for puzzle in library.puzzles where puzzle.theme == "endgame" {
            let ending = try #require(puzzle.solutionLine, "\(puzzle.id)")
            #expect(puzzle.solution.count == 1 && puzzle.solution[0].accept.count == 1, "\(puzzle.id)")
            var game = try puzzle.startingGame()
            for (index, cell) in ([puzzle.solution[0].accept[0]] + ending.line).enumerated() {
                try game.puzzlePlace(cell, by: index % 2 == 0 ? Puzzle.solverSeat : Puzzle.opponentSeat)
            }
            #expect(game.isOver, "\(puzzle.id)")
            #expect(game.players[0].score - game.players[1].score == ending.finalDiff, "\(puzzle.id)")
            if puzzle.goal.kind == .draw {
                #expect(ending.finalDiff == 0, "\(puzzle.id)")
            } else {
                #expect(ending.finalDiff > 0, "\(puzzle.id)")
            }
            checked += 1
        }
        #expect(checked == 10)
        #expect(library.puzzles.filter { $0.theme != "endgame" }.allSatisfy { $0.solutionLine == nil })
    }

    /// `win` means a win under the game's own rule, and `draw` a draw on points, shapes and diamonds.
    @Test func exactAnswersLeadToTheResultAsked() throws {
        for puzzle in library.puzzles where puzzle.goal.kind?.isExact == true && puzzle.solution.count == 1 {
            var game = try puzzle.startingGame()
            try game.puzzlePlace(puzzle.solution[0].accept[0], by: Puzzle.solverSeat)
            guard game.isOver else { continue }
            let diff = game.players[0].score - game.players[1].score
            switch puzzle.goal.kind {
            case .win: #expect(diff > 0, "\(puzzle.id)")
            case .draw: #expect(game.isDraw, "\(puzzle.id)")
            default: break
            }
        }
    }
}

@Suite("Puzzle decoding")
struct PuzzleDecodingTests {
    private func decode(_ json: String) throws -> Puzzle {
        try JSONDecoder().decode(Puzzle.self, from: Data(json.utf8))
    }

    private let combo = """
    {"schema_version":1,"id":"combo-5x5-001","revision":1,"board_size":5,
     "setup":[[1,2,1],[2,0,0],[1,3,1],[2,0,3],[1,3,2],[2,1,4],[1,2,3],[2,4,0],[1,3,3],[2,4,2]],
     "to_move":1,"goal":{"type":"max_gain"},"solution":[{"accept":[[2,2]]}],
     "theme":"combo","difficulty":2,
     "text":{"title":"Two at once","prompt":"Score the most with one tile.","hint":"One cell finishes two squares.","explanation":"Completing two shapes with one tile raises your multiplier to 2."},
     "expect":{"setup":{"scores":[0,0],"multipliers":[1,1],"shapes":[[0,0],[0,0]]},
               "steps":[{"score_increase":16,"multiplier_after":2,"completed":2}]},
     "analysis":{"engine":"0.1.0","best":16},"some_future_field":true}
    """

    @Test func decodesTheWorkedExampleAndIgnoresUnknownFields() throws {
        let puzzle = try decode(combo)
        #expect(puzzle.isPlayable)
        #expect(puzzle.setup.first == PuzzlePlacement(seat: 1, cell: Cell(row: 2, col: 1)))
        #expect(puzzle.solution == [PuzzleStep(accept: [Cell(row: 2, col: 2)])])
        #expect(puzzle.goal.kind == .maxGain)
        let derived = try puzzle.deriveExpect()
        #expect(derived == puzzle.expect)
    }

    @Test func roundTripsThroughTheWireFormat() throws {
        for original in library.puzzles {
            let data = try JSONEncoder().encode(original)
            let decoded = try JSONDecoder().decode(Puzzle.self, from: data)
            #expect(decoded == original, "\(original.id)")
        }
    }

    @Test func anUnknownGoalDecodesButIsNotPlayable() throws {
        let puzzle = try decode(combo.replacingOccurrences(of: "\"max_gain\"", with: "\"most_shapes\""))
        #expect(puzzle.goal.kind == nil)
        #expect(!puzzle.isPlayable)
        #expect(throws: PuzzleError.unsupported) { try PuzzleRun(puzzle: puzzle) }
    }

    @Test func aFutureSchemaVersionDecodesToAStub() throws {
        let puzzle = try decode(#"{"schema_version":2,"id":"daily-future-001","layout":{"anything":1}}"#)
        #expect(puzzle.id == "daily-future-001")
        #expect(!puzzle.isPlayable)
    }

    @Test func goalAndThemeLabels() {
        #expect(PuzzleCopy.goalLabel(PuzzleGoal(.maxGain)) == "Score the most this move")
        #expect(PuzzleCopy.goalLabel(PuzzleGoal(.bestNet, plies: 2)) == "Best move, counting Red's reply")
        #expect(PuzzleCopy.goalLabel(PuzzleGoal(.bestNet, plies: 3)) == "Best move, three moves deep")
        #expect(PuzzleCopy.goalLabel(PuzzleGoal(.win)) == "Win the game")
        #expect(PuzzleCopy.goalLabel(PuzzleGoal(.draw)) == "Save the draw")
        #expect(PuzzleCopy.goalLabel(PuzzleGoal(.maxMargin)) == "Win by the most")
        #expect(PuzzleCopy.themeLabel("keep_chain") == "Keep the chain")
        #expect(PuzzleCopy.themeLabel("new_theme") == "New theme")
        // Every theme in the shipped content has its own label.
        for theme in Set(library.puzzles.map(\.theme)) {
            #expect(!PuzzleCopy.themeLabel(theme).contains("_"))
        }
    }

    @Test func shareTextMatchesTheWeb() {
        #expect(PuzzleCopy.shareText(number: 4, mistakes: 1, streak: 3, url: "https://square-off.com/puzzles/daily")
            == "Square Off Daily #4\nSolved in 2 tries · 3-day streak\nhttps://square-off.com/puzzles/daily")
        #expect(PuzzleCopy.shareText(number: 1, mistakes: 0, streak: 1, url: "u") == "Square Off Daily #1\nSolved first try\nu")
        #expect(PuzzleCopy.shareText(number: 9, mistakes: 0, streak: nil, url: "u") == "Square Off Daily #9\nSolved first try\nu")
    }
}

@Suite("Puzzle run")
struct PuzzleRunTests {
    private let t0 = Date(timeIntervalSince1970: 1_000)

    @Test func aCorrectOneMovePuzzleIsSolvedFirstTry() throws {
        var run = try PuzzleRun(puzzle: puzzle("combo-5x5-001"), startedAt: t0)
        #expect(run.status == .awaiting)
        #expect(run.activeSeat == Puzzle.solverSeat)

        let result = run.tap(Cell(row: 2, col: 2), now: t0.addingTimeInterval(4.1))
        #expect(result?.scoreIncrease == 16)
        #expect(run.status == .solved)
        #expect(run.feedback == .init(.correct, "Blue completes a 2×2 square and a 2×2 square at once: (4 + 4) × 2 = 16."))
        #expect(run.outcome == PuzzleOutcome(solved: true, mistakes: 0, hintsUsed: 0, solutionShown: false,
                                              durationMs: 4100, firstMove: Cell(row: 2, col: 2)))
        #expect(PuzzleCopy.resultTitle(mistakes: 0, solutionShown: false) == "Solved first try")
    }

    @Test func aWrongMaxGainMoveSaysWhatItScoredAndWaitsForRetry() throws {
        var run = try PuzzleRun(puzzle: puzzle("combo-5x5-001"), startedAt: t0)
        // The tempting diamond: 8 points, not the 16 on offer.
        run.tap(Cell(row: 1, col: 2), now: t0)
        #expect(run.status == .wrong)
        #expect(run.pending.isEmpty)
        #expect(run.feedback == .init(.wrong, "That scores 8 points. Another cell scores more."))
        #expect(run.mistakes == 1)
        #expect(run.outcome == nil)
        // The wrong board stays until the player asks for another go.
        let ignored = run.tap(Cell(row: 2, col: 2), now: t0)
        #expect(ignored == nil)

        run.retry()
        #expect(run.status == .awaiting)
        let start = try run.puzzle.startingGame()
        #expect(run.game == start)
        #expect(run.feedback == nil)

        run.tap(Cell(row: 4, col: 4), now: t0)
        #expect(run.feedback == .init(.wrong, "That scores nothing. Look for a cell that completes a shape."))
        run.retry()
        run.tap(Cell(row: 2, col: 2), now: t0.addingTimeInterval(20))
        #expect(run.outcome == PuzzleOutcome(solved: true, mistakes: 2, hintsUsed: 0, solutionShown: false,
                                              durationMs: 20_000, firstMove: Cell(row: 1, col: 2)))
        #expect(PuzzleCopy.resultTitle(mistakes: 2, solutionShown: false) == "Solved in 3 tries")
    }

    @Test func aScriptedReplyLeadsToTheSecondStep() throws {
        var run = try PuzzleRun(puzzle: puzzle("fork-5x5-001"), startedAt: t0)
        #expect(run.stepCount == 2)

        run.tap(Cell(row: 1, col: 1), now: t0)
        #expect(run.status == .replying)
        #expect(run.pending == [.init(seat: Puzzle.opponentSeat, cell: Cell(row: 1, col: 0))])
        #expect(run.activeSeat == Puzzle.opponentSeat)
        #expect(run.feedback == .init(.correct, "Blue places a tile."))
        // Taps wait for Red.
        let early = run.tap(Cell(row: 1, col: 2), now: t0)
        #expect(early == nil)

        run.advance()
        #expect(run.status == .awaiting)
        #expect(run.stepIndex == 1)
        #expect(run.feedback == .init(.info, "Red places a tile. Your move."))

        run.tap(Cell(row: 1, col: 2), now: t0.addingTimeInterval(9))
        #expect(run.status == .solved)
        #expect(run.feedback == .init(.correct, "Blue completes a 2×2 square: +4."))
        #expect(run.outcome?.solved == true)
        #expect(run.outcome?.firstMove == Cell(row: 1, col: 1))
    }

    @Test func aWrongBestNetMoveShowsRedsAnswer() throws {
        let puzzle = try puzzle("block-4x4-001")
        var run = try PuzzleRun(puzzle: puzzle, startedAt: t0)
        let game = try puzzle.startingGame()
        // Any wrong cell that leaves Red a scoring reply.
        let wrong = try #require(game.board.emptyCells.first { cell in
            guard !puzzle.solution[0].accept.contains(cell) else { return false }
            var copy = game
            _ = try? copy.puzzlePlace(cell, by: Puzzle.solverSeat)
            return copy.gains(for: Puzzle.opponentSeat).contains { $0.gain > 0 }
        })

        run.tap(wrong, now: t0)
        #expect(run.status == .refuting)
        #expect(run.feedback == .init(.wrong, "Not this one. Watch Red's answer."))
        #expect(run.pending.count == 1)
        #expect(run.pending.first?.seat == Puzzle.opponentSeat)

        let played = run.advance()
        let reply = try #require(played)
        #expect(reply.scoreIncrease > 0)
        #expect(run.status == .wrong)
        let text = try #require(run.feedback?.text)
        #expect(text.hasPrefix("Red scores \(PuzzleCopy.points(reply.scoreIncrease)) in reply, so you end "))
        #expect(text.hasSuffix(". A better move exists."))
        #expect(run.mistakes == 1)
    }

    @Test func aWrongWinMovePlaysTheRefutationToTheEnd() throws {
        let puzzle = try puzzle("endgame-4x4-001")
        var run = try PuzzleRun(puzzle: puzzle, startedAt: t0)
        let refutation = try #require(puzzle.refutations.first)

        run.tap(refutation.move, now: t0)
        #expect(run.status == .refuting)
        #expect(run.feedback == .init(.wrong, "Not this one. Watch how it ends."))
        #expect(run.pending.map(\.cell) == refutation.line)
        #expect(run.pending.first?.seat == Puzzle.opponentSeat)

        runScript(&run)
        #expect(run.status == .wrong)
        #expect(run.game.isOver)
        #expect(run.feedback == .init(.wrong, "Red wins by \(-refutation.finalDiff)."))
        #expect(run.game.players[0].score - run.game.players[1].score == refutation.finalDiff)

        run.retry()
        run.tap(puzzle.solution[0].accept[0], now: t0)
        runScript(&run)
        #expect(run.status == .solved)
    }

    @Test func theRightEndgameMoveIsPlayedOutToTheLastCell() throws {
        let puzzle = try puzzle("endgame-4x4-001")
        let ending = try #require(puzzle.solutionLine)
        var run = try PuzzleRun(puzzle: puzzle, startedAt: t0)

        run.tap(puzzle.solution[0].accept[0], now: t0.addingTimeInterval(12))
        #expect(run.status == .finishing)
        #expect(!run.isFinished)
        #expect(run.feedback == .init(.correct, "That is the move. Watch how it ends."))
        #expect(run.pending.map(\.cell) == ending.line)
        #expect(run.pending.first?.seat == Puzzle.opponentSeat)
        #expect(run.activeSeat == Puzzle.opponentSeat)
        // The attempt is over and can be recorded before the rest of the game is shown.
        let recorded = try #require(run.outcome)
        #expect(recorded.solved && recorded.mistakes == 0 && recorded.durationMs == 12_000)
        // Nothing restarts it.
        run.retry()
        run.reveal()
        run.tap(ending.line[0], now: t0)
        #expect(run.status == .finishing)
        #expect(run.pending.count == ending.line.count)

        runScript(&run)
        #expect(run.status == .solved)
        #expect(run.isFinished)
        #expect(run.game.isOver)
        #expect(run.game.players[0].score - run.game.players[1].score == ending.finalDiff)
        #expect(run.feedback == .init(.correct, "Blue wins by 4."))
        #expect(run.ending == "Blue wins by 4.")
        #expect(run.outcome == recorded)
    }

    @Test func aPuzzleWithoutASolutionLineEndsAtTheAnswer() throws {
        let stored = try puzzle("endgame-4x4-001")
        let older = Puzzle(id: stored.id, revision: stored.revision, boardSize: stored.boardSize, setup: stored.setup,
                           goal: stored.goal, solution: stored.solution, refutations: stored.refutations,
                           theme: stored.theme, difficulty: stored.difficulty, text: stored.text, expect: stored.expect)
        var run = try PuzzleRun(puzzle: older, startedAt: t0)
        run.tap(older.solution[0].accept[0], now: t0)
        #expect(run.status == .solved)
        #expect(run.pending.isEmpty)
        #expect(run.ending == nil)
        #expect(!run.game.isOver)
    }

    @Test func endingWordingForEveryOutcome() {
        #expect(PuzzleCopy.ending(finalDiff: 4) == "Blue wins by 4.")
        #expect(PuzzleCopy.ending(finalDiff: 0) == "The game ends level: a draw.")
        #expect(PuzzleCopy.ending(finalDiff: -3) == "Red wins by 3.")
    }

    @Test func aWrongDrawMoveSaysOneMoveHoldsTheDraw() throws {
        let puzzle = try puzzle("endgame-5x5-008")
        #expect(puzzle.goal.kind == .draw)
        var run = try PuzzleRun(puzzle: puzzle, startedAt: t0)
        let refutation = try #require(puzzle.refutations.first)

        run.tap(refutation.move, now: t0)
        runScript(&run)
        #expect(run.feedback == .init(.wrong, "Red wins by \(-refutation.finalDiff). One move holds the draw."))

        run.retry()
        run.tap(puzzle.solution[0].accept[0], now: t0)
        #expect(run.status == .finishing)
        runScript(&run)
        #expect(run.status == .solved)
        #expect(run.game.isOver)
        #expect(run.game.players[0].score == run.game.players[1].score)
        #expect(run.ending == "The game ends level: a draw.")
        #expect(run.outcome?.mistakes == 1)
    }

    @Test func exactVerdictWordingForEveryOutcome() {
        #expect(PuzzleCopy.exactVerdict(goal: .win, finalDiff: -3) == "Red wins by 3.")
        #expect(PuzzleCopy.exactVerdict(goal: .draw, finalDiff: -3) == "Red wins by 3. One move holds the draw.")
        #expect(PuzzleCopy.exactVerdict(goal: .win, finalDiff: 0) == "That only ends level on points.")
        #expect(PuzzleCopy.exactVerdict(goal: .maxMargin, finalDiff: 5) == "That wins by 5. A bigger win is possible.")
        #expect(PuzzleCopy.exactVerdict(goal: .win, finalDiff: 5) == "That wins by 5, but it is not the move asked for.")
    }

    @Test func oneHintPerStepMarksARegionThatHoldsTheAnswer() throws {
        var run = try PuzzleRun(puzzle: puzzle("fork-5x5-001"), startedAt: t0)
        #expect(run.markers.isEmpty)

        run.hint()
        run.hint()
        #expect(run.hintsUsed == 1)
        #expect(run.isHintShowing)
        var marked = run.markers
        #expect(marked[Cell(row: 1, col: 1)] == .hint)
        #expect(marked.values.allSatisfy { $0 == .hint })
        // The web places this region at rows 1–3, columns 1–3 (seed 756); only empty cells are marked.
        #expect(marked.keys.allSatisfy { (1...3).contains($0.row) && (1...3).contains($0.col) })
        #expect(marked.keys.allSatisfy { run.game.board[$0] == nil })

        run.tap(Cell(row: 1, col: 1), now: t0)
        #expect(run.markers.isEmpty)
        run.advance()
        #expect(!run.isHintShowing)
        run.hint()
        #expect(run.hintsUsed == 2)
        marked = run.markers
        // Second step: rows 0–2, columns 2–4.
        #expect(marked[Cell(row: 1, col: 2)] == .hint)
        #expect(marked.keys.allSatisfy { (0...2).contains($0.row) && (2...4).contains($0.col) })
    }

    /// Vectors from the web's `idSeed` and region maths (`puzzle-session.ts`), so a hint looks
    /// the same on both clients.
    @Test(arguments: [
        ("square-4x4-001", 457, 0, 0),
        ("combo-5x5-001", 5699, 0, 2),
        ("block-4x4-001", 53, 0, 0),
        ("fork-5x5-001", 756, 1, 1),
        ("chain-7x7-001", 768, 4, 3),
        ("endgame-4x4-001", 421, 1, 0),
        ("endgame-5x5-008", 2871, 2, 1),
    ])
    func hintRegionMatchesTheWeb(_ id: String, _ seed: Int, _ top: Int, _ left: Int) throws {
        #expect(PuzzleRun.idSeed(id) == seed)
        var run = try PuzzleRun(puzzle: puzzle(id), startedAt: t0)
        run.hint()
        let span = min(3, run.game.board.size)
        var expected: Set<Cell> = []
        for row in top..<(top + span) {
            for col in left..<(left + span) where run.game.board[row, col] == nil {
                expected.insert(Cell(row: row, col: col))
            }
        }
        #expect(Set(run.markers.keys) == expected)
        #expect(expected.contains(run.puzzle.solution[0].accept[0]))
    }

    @Test func showingTheSolutionMarksAnswersAndRecordsNotSolved() throws {
        var run = try PuzzleRun(puzzle: puzzle("fork-5x5-001"), startedAt: t0)
        run.tap(Cell(row: 4, col: 0), now: t0)
        runScript(&run)
        #expect(run.status == .wrong)

        run.reveal()
        #expect(run.status == .awaiting)
        #expect(run.solutionShown)
        #expect(run.markers == [Cell(row: 1, col: 1): .answer])
        // Hints do nothing more once the answer is marked, and a second reveal changes nothing.
        run.reveal()

        run.tap(Cell(row: 1, col: 1), now: t0)
        run.advance()
        #expect(run.markers == [Cell(row: 1, col: 2): .answer])
        run.tap(Cell(row: 1, col: 2), now: t0.addingTimeInterval(30))

        #expect(run.status == .solved)
        #expect(run.outcome == PuzzleOutcome(solved: false, mistakes: 1, hintsUsed: 0, solutionShown: true,
                                              durationMs: 30_000, firstMove: Cell(row: 4, col: 0)))
        #expect(PuzzleCopy.resultTitle(mistakes: 1, solutionShown: true) == "Solution shown")
        // A finished run ignores everything.
        run.retry()
        run.reveal()
        #expect(run.status == .solved)
    }

    @Test func everyBundledPuzzleCanBeSolvedByItsSolution() throws {
        for puzzle in library.puzzles {
            var run = try PuzzleRun(puzzle: puzzle, startedAt: t0)
            for step in puzzle.solution {
                run.tap(step.accept[0], now: t0)
                runScript(&run)
            }
            #expect(run.status == .solved, "\(puzzle.id)")
            #expect(run.outcome?.solved == true, "\(puzzle.id)")
            #expect(run.mistakes == 0, "\(puzzle.id)")
        }
    }

    @Test func everyWrongFirstMoveEndsInAVerdict() throws {
        for puzzle in library.puzzles {
            let start = try puzzle.startingGame()
            for cell in start.board.emptyCells where !puzzle.solution[0].accept.contains(cell) {
                var run = try PuzzleRun(puzzle: puzzle, startedAt: t0)
                run.tap(cell, now: t0)
                runScript(&run)
                #expect(run.status == .wrong, "\(puzzle.id) \(cell)")
                #expect(run.feedback?.tone == .wrong, "\(puzzle.id) \(cell)")
                #expect(run.mistakes == 1)
            }
        }
    }
}

/// Opt-in: every pack in a folder of the web repo, the daily pool included, through this engine.
/// The pool is never copied into this repo, so the check reads it where it lives:
/// `SQUAREOFF_PUZZLE_PACKS=<web repo>/square-off-app/server/src/puzzles/packs swift test --filter ExternalPacks`.
@Suite("External puzzle packs", .enabled(if: ProcessInfo.processInfo.environment["SQUAREOFF_PUZZLE_PACKS"] != nil))
struct ExternalPacksTests {
    @Test func everyPuzzleIsPlayableAndMatchesItsExpect() throws {
        let folder = URL(fileURLWithPath: try #require(ProcessInfo.processInfo.environment["SQUAREOFF_PUZZLE_PACKS"]))
        let files = try FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)
            .filter { $0.pathExtension == "json" && $0.lastPathComponent != "daily.json" }
        var count = 0
        var goals: [String: Int] = [:]
        var lines = 0
        for file in files {
            let pack = try JSONDecoder().decode(PuzzlePack.self, from: Data(contentsOf: file))
            for puzzle in pack.puzzles {
                count += 1
                goals[puzzle.goal.type, default: 0] += 1
                #expect(puzzle.isPlayable, "\(puzzle.id)")
                let derived = try puzzle.deriveExpect()
                #expect(derived == puzzle.expect, "\(puzzle.id)")
                for refutation in puzzle.refutations {
                    var game = try puzzle.startingGame()
                    for (index, cell) in ([refutation.move] + refutation.line).enumerated() {
                        try game.puzzlePlace(cell, by: index % 2 == 0 ? Puzzle.solverSeat : Puzzle.opponentSeat)
                    }
                    #expect(game.players[0].score - game.players[1].score == refutation.finalDiff, "\(puzzle.id)")
                }
                var run = try PuzzleRun(puzzle: puzzle)
                for step in puzzle.solution {
                    run.tap(step.accept[0])
                    while !run.pending.isEmpty { run.advance() }
                }
                #expect(run.status == .solved, "\(puzzle.id)")
                if puzzle.theme == "endgame" {
                    // The line after the answer was played to the last cell and ends where it says.
                    let ending = try #require(puzzle.solutionLine, "\(puzzle.id)")
                    lines += 1
                    #expect(run.game.isOver, "\(puzzle.id)")
                    #expect(run.game.players[0].score - run.game.players[1].score == ending.finalDiff, "\(puzzle.id)")
                }
            }
        }
        print("external packs: \(files.count) files, \(count) puzzles, \(lines) solution lines, goals \(goals.sorted { $0.key < $1.key })")
        #expect(count > 0)
    }
}
