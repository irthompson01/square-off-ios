import Foundation
import Observation
import SquareOffCore
import SwiftUI

/// One puzzle on screen: `PuzzleRun` (the rules of an attempt) plus what a screen adds to it,
/// the pause before each scripted move, tile spins, sounds and haptic triggers.
@Observable
final class PuzzleSession: Identifiable {
    /// The pause before Red's reply or each move of a line to the end (web `SCRIPTED_MOVE_MS`).
    static let scriptedMoveDelay: Duration = .milliseconds(750)
    /// The same with Reduce Motion on.
    static let reducedMotionDelay: Duration = .milliseconds(120)

    private(set) var run: PuzzleRun
    private(set) var spins: [Cell: SpinEvent] = [:]
    /// Bumped on every tile placed and on every scoring move (haptics).
    private(set) var placeCount = 0
    private(set) var scoreCount = 0
    /// Called once, when the last move of the answer is played: before the rest of an endgame
    /// is shown on the board.
    var onFinished: ((PuzzleOutcome) -> Void)?
    /// Overrides the pause before scripted moves (tests use `.zero`).
    var scriptDelay: Duration?
    var playsSounds = true

    private var spinSequence = 0
    private var scriptTask: Task<Void, Never>?
    private var didReportFinish = false
    private let now: () -> Date

    init(puzzle: Puzzle, now: @escaping () -> Date = Date.init) throws {
        self.now = now
        run = try PuzzleRun(puzzle: puzzle, startedAt: now())
    }

    var puzzle: Puzzle { run.puzzle }
    var markers: [Cell: TileMarker] {
        run.markers.mapValues { $0 == .hint ? TileMarker.hint : TileMarker.answer }
    }
    var canTap: Bool { run.status == .awaiting }
    /// A scripted move is on its way: the help buttons wait.
    var isScripting: Bool { run.status == .replying || run.status == .refuting || run.status == .finishing }

    func tap(_ cell: Cell) {
        guard let result = run.tap(cell, now: now()) else { return }
        played(result)
    }

    func hint() { run.hint() }

    func reveal() {
        cancelScript()
        run.reveal()
        spins = [:]
    }

    func retry() {
        cancelScript()
        run.retry()
        spins = [:]
    }

    /// The screen went away: no more scripted moves.
    func stop() { cancelScript() }

    /// Plays every scripted move now, without the pauses (tests and debug screenshots).
    func finishScript() {
        cancelScript()
        while let result = run.advance() {
            spinSequence += 1
            placeCount += 1
            if result.newShapeCount > 0 { scoreCount += 1 }
        }
        reportFinishIfNeeded()
    }

    // MARK: Internals

    private func played(_ result: MoveResult) {
        spinSequence += 1
        let events = SpinSchedule.events(for: result, sequence: spinSequence, continuousIndex: false)
        for (tile, event) in events { spins[tile] = event }
        placeCount += 1
        if result.newShapeCount > 0 { scoreCount += 1 }
        if playsSounds { SoundPlayer.shared.play(result.newShapeCount > 0 ? .spin : .place) }

        reportFinishIfNeeded()
        scheduleScript()
    }

    private func reportFinishIfNeeded() {
        guard let outcome = run.outcome, !didReportFinish else { return }
        didReportFinish = true
        onFinished?(outcome)
    }

    private func scheduleScript() {
        guard !run.pending.isEmpty else { return }
        cancelScript()
        let delay = scriptDelay ?? (UIAccessibility.isReduceMotionEnabled ? Self.reducedMotionDelay : Self.scriptedMoveDelay)
        scriptTask = Task { [weak self] in
            while let self, !self.run.pending.isEmpty {
                if delay > .zero { try? await Task.sleep(for: delay) }
                guard !Task.isCancelled else { return }
                guard let result = self.run.advance() else { return }
                self.scriptTask = nil
                self.played(result)
                return
            }
        }
    }

    private func cancelScript() {
        scriptTask?.cancel()
        scriptTask = nil
    }
}
