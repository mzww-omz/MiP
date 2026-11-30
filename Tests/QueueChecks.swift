import Foundation

@main struct QueueChecks {
    static func main() {
        shuffleCycle()
        historyAndToggle()
        manualQueue()
        libraryRefresh()
        repeatCycles()
        unavailableTracks()
        print("Queue, shuffle and library refresh checks passed")
    }

    private static func shuffleCycle() {
        var queue = PlaybackQueue<Int>()
        queue.reset(Array(1...30) + [30])
        queue.setShuffle(true, seed: 23)
        let order = queue.upcoming.map(\.item)
        precondition(queue.current == 1)
        precondition(Set(order) == Set(2...30) && order != Array(2...30))
        queue.setShuffle(true, seed: 49)
        precondition(queue.upcoming.map(\.item) == order)
        for track in order { precondition(queue.next() == track) }
        precondition(queue.next() == nil && queue.current == order.last)
    }

    private static func historyAndToggle() {
        var queue = PlaybackQueue<Int>()
        queue.reset(Array(1...10))
        precondition(queue.next() == 2)
        queue.setShuffle(true, seed: 23)
        precondition(queue.current == 2)
        let shuffled = queue.upcoming.map(\.item)
        precondition(queue.next() == shuffled[0])
        precondition(queue.next() == shuffled[1])
        precondition(queue.previous() == shuffled[0])
        queue.setShuffle(false)
        precondition(queue.current == shuffled[0])
        precondition(queue.upcoming.map(\.item) ==
                     [shuffled[1]] + Array(3...10).filter { !shuffled.prefix(2).contains($0) })
        queue.setShuffle(true, seed: 49)
        precondition(queue.previous() == 2)
        precondition(queue.previous() == 1)
        precondition(queue.previous() == nil)
        for track in [2, shuffled[0], shuffled[1]] { precondition(queue.next() == track) }
    }

    private static func manualQueue() {
        var queue = PlaybackQueue<Int>()
        queue.reset([1, 2, 3, 4, 5, 6])
        queue.enqueueNext(6)
        let moved = queue.upcoming.first { $0.item == 4 }!
        queue.move(moved.id, by: -2)
        queue.remove(queue.upcoming.first { $0.item == 3 }!.id)
        precondition(queue.upcoming.map(\.item) == [6, 4, 2, 5])
        queue.setShuffle(true, seed: 23)
        precondition(Array(queue.upcoming.prefix(2).map(\.item)) == [6, 4])
        queue.setShuffle(false)
        precondition(queue.upcoming.map(\.item) == [6, 4, 2, 5])
        let selected = queue.upcoming.last!
        precondition(queue.select(selected.id) == 5)
        precondition(queue.selectFromLibrary(1) == 1)
        precondition(queue.previous() == 5)
        precondition(queue.next() == 1)
        precondition(queue.next() == 6)
        precondition(queue.next() == 4)
        precondition(queue.next() == 2)
        precondition(queue.next() == nil)

        queue.reset(Array(1...10))
        queue.move(queue.upcoming[0].id, by: 1)
        queue.setShuffle(true, seed: 23)
        precondition(queue.upcoming.prefix(2).map(\.item) == [3, 2])
        queue.setShuffle(false)
        precondition(queue.upcoming.map(\.item) == [3, 2] + Array(4...10))
    }

    private static func libraryRefresh() {
        let first = URL(fileURLWithPath: "/music/one/track.flac")
        let second = URL(fileURLWithPath: "/music/two/track.flac")
        let third = URL(fileURLWithPath: "/music/three/new.flac")
        var queue = PlaybackQueue<URL>()
        queue.reset([first, second, second])
        queue.reconcile([third, second], keepCurrent: true)
        precondition(queue.current == first && queue.upcoming.map(\.item) == [third, second])
        precondition(queue.next() == third)
        precondition(queue.previous() == nil)
        precondition(queue.next() == second)
        queue.reconcile([third])
        queue.reconcile([third, second])
        precondition(queue.upcoming.isEmpty)
        queue.reset([first], shuffled: true)
        precondition(queue.current == first && queue.previous() == nil && queue.upcoming.isEmpty)
    }

    private static func repeatCycles() {
        var queue = PlaybackQueue<Int>()
        queue.setShuffle(true)
        precondition(!queue.canAdvance(repeating: true))
        precondition(queue.next(repeating: true) == nil)
        queue.reset([1], shuffled: true)
        precondition(queue.current == 1 && queue.next() == nil)
        precondition(queue.canAdvance(repeating: true))
        precondition(queue.next(repeating: true) == 1)
        precondition(queue.previous() == 1)
        precondition(queue.next() == 1)
        queue.reset([1, 2, 3, 4], shuffled: true)
        while queue.next() != nil {}
        let last = queue.current!
        let first = queue.next(repeating: true)!
        precondition(first != last)
        let remaining = queue.upcoming.map(\.item)
        precondition(Set([first] + remaining) == [1, 2, 3, 4])
        precondition(queue.previous() == last)
        let replay = queue.upcoming.first!
        precondition(replay.item == first && Set(queue.upcoming.map(\.id)).count == queue.upcoming.count)
        precondition(queue.next() == first && queue.upcoming.map(\.item) == remaining)

        for _ in 0..<32 {
            queue.reset([1, 2, 3])
            precondition(queue.next() == 2)
            precondition(queue.next() == 3)
            queue.setShuffle(true)
            precondition(queue.next(repeating: true, accepting: { $0 != 1 }) == 2)
            precondition(queue.next(accepting: { $0 != 1 }) == 3)
        }
    }

    private static func unavailableTracks() {
        var queue = PlaybackQueue<Int>()
        queue.reset([1, 2])
        precondition(queue.next(skippingCurrent: true) == 2)
        precondition(queue.previous() == nil && queue.current == 2)
        queue.reset([1, 2, 3])
        precondition(queue.next(accepting: { $0 != 2 }) == 3)
        precondition(queue.previous() == 1)
        precondition(queue.next() == 3)
        var attempts: [Int] = []
        precondition(queue.next(repeating: true, accepting: { attempts.append($0); return false }) == nil)
        precondition(attempts.count == 3 && Set(attempts) == [1, 2, 3])
        precondition(queue.current == 3 && queue.upcoming.isEmpty)
        precondition(queue.previous(accepting: { _ in false }) == nil && queue.current == 3)
    }
}
