import Foundation

struct PlaybackQueue<Item: Hashable> {
    struct Entry: Identifiable {
        let id = UUID()
        let item: Item
        fileprivate var isPriority = false
    }

    private(set) var current: Item?
    private(set) var upcoming: [Entry] = []
    private(set) var library: [Item] = []
    private(set) var shuffle = false
    private var history: [Item] = []
    private var includedInCycle: Set<Item> = []
    private var order: [Item: Int] = [:]

    mutating func reset(_ items: [Item], shuffled: Bool = false) {
        self = Self()
        shuffle = shuffled
        reconcile(items)
    }

    mutating func reconcile(_ items: [Item], keepCurrent: Bool = false) {
        order = Dictionary(items.enumerated().map { ($0.element, $0.offset) }, uniquingKeysWith: { first, _ in first })
        library = items.enumerated().compactMap { order[$0.element] == $0.offset ? $0.element : nil }
        if let current, !keepCurrent && order[current] == nil { self.current = nil }
        upcoming.removeAll { order[$0.item] == nil }
        history.removeAll { order[$0] == nil }
        var fresh = library.filter { includedInCycle.insert($0).inserted && $0 != current }
        if shuffle { fresh.shuffle() }
        upcoming.append(contentsOf: fresh.map { Entry(item: $0) })
        if !shuffle { reorderAutomatic() }
        if current == nil, !upcoming.isEmpty { current = upcoming.removeFirst().item }
    }

    mutating func setShuffle(_ enabled: Bool, seed: UInt64 = .random(in: .min ... .max)) {
        guard shuffle != enabled else { return }
        shuffle = enabled
        reorderAutomatic(seed: seed)
    }

    private mutating func reorderAutomatic(seed: UInt64 = .random(in: .min ... .max)) {
        let slots = upcoming.indices.filter { !upcoming[$0].isPriority }
        var entries = slots.map { upcoming[$0] }
        if shuffle {
            var generator = ShuffleGenerator(seed: seed)
            entries.shuffle(using: &generator)
        } else {
            entries.sort { order[$0.item, default: .max] < order[$1.item, default: .max] }
        }
        for (index, entry) in zip(slots, entries) { upcoming[index] = entry }
    }

    func canAdvance(repeating: Bool) -> Bool {
        !upcoming.isEmpty || (repeating && !library.isEmpty)
    }

    @discardableResult
    mutating func next(repeating: Bool = false, skippingCurrent: Bool = false,
                       accepting: (Item) -> Bool = { _ in true }) -> Item? {
        var attempted: Set<Item> = []
        if skippingCurrent, let current { attempted.insert(current) }
        if let item = takeNext(attempted: &attempted, accepting: accepting) {
            return activate(item, rememberCurrent: !skippingCurrent)
        }
        guard repeating, !library.isEmpty else { return nil }
        includedInCycle = Set(library)
        upcoming = library.map { Entry(item: $0) }
        if shuffle { upcoming.shuffle() }

        // Try every other track before replaying the last track at a shuffle boundary.
        let lastIndex = shuffle ? upcoming.firstIndex { $0.item == current } : nil
        let last = lastIndex.map { upcoming.remove(at: $0) }
        let count = upcoming.count
        let preferred = takeNext(attempted: &attempted, accepting: accepting)
        if let last, let lastIndex {
            let consumed = count - upcoming.count
            upcoming.insert(last, at: max(0, lastIndex - consumed))
        }
        guard let item = preferred ?? takeNext(attempted: &attempted, accepting: accepting) else { return nil }
        return activate(item, rememberCurrent: !skippingCurrent)
    }

    private mutating func takeNext(attempted: inout Set<Item>, accepting: (Item) -> Bool) -> Item? {
        guard let index = upcoming.firstIndex(where: { attempted.insert($0.item).inserted && accepting($0.item) }) else {
            upcoming.removeAll()
            return nil
        }
        let item = upcoming[index].item
        upcoming.removeFirst(index + 1)
        return item
    }

    mutating func previous(accepting: (Item) -> Bool = { _ in true }) -> Item? {
        var attempted: Set<Item> = []
        while let previous = history.popLast() {
            guard attempted.insert(previous).inserted && accepting(previous) else { continue }
            if let current, order[current] != nil {
                upcoming.insert(Entry(item: current, isPriority: true), at: 0)
            }
            current = previous
            return previous
        }
        return nil
    }

    @discardableResult
    mutating func select(_ id: Entry.ID, accepting: (Item) -> Bool = { _ in true }) -> Item? {
        guard let index = upcoming.firstIndex(where: { $0.id == id }) else { return nil }
        let item = upcoming.remove(at: index).item
        return accepting(item) ? activate(item) : nil
    }

    @discardableResult
    mutating func selectFromLibrary(_ item: Item, accepting: (Item) -> Bool = { _ in true }) -> Item? {
        guard order[item] != nil else { return nil }
        if let entry = upcoming.first(where: { $0.item == item }) {
            return select(entry.id, accepting: accepting)
        }
        return accepting(item) ? activate(item) : nil
    }

    mutating func enqueueNext(_ item: Item) {
        guard order[item] != nil, item != current else { return }
        var entry = Entry(item: item, isPriority: true)
        if let index = upcoming.firstIndex(where: { $0.item == item }) {
            entry = upcoming.remove(at: index)
            entry.isPriority = true
        }
        upcoming.insert(entry, at: 0)
    }

    mutating func move(_ id: Entry.ID, by offset: Int) {
        guard let index = upcoming.firstIndex(where: { $0.id == id }),
              offset >= -index, offset < upcoming.count - index, offset != 0 else { return }
        let destination = index + offset
        let entry = upcoming.remove(at: index)
        upcoming.insert(entry, at: destination)
        for slot in min(index, destination)...max(index, destination) {
            upcoming[slot].isPriority = true
        }
    }

    mutating func remove(_ id: Entry.ID) {
        upcoming.removeAll { $0.id == id }
    }

    private mutating func activate(_ item: Item, rememberCurrent: Bool = true) -> Item {
        if rememberCurrent, let current, order[current] != nil { history.append(current) }
        current = item
        return item
    }
}

private struct ShuffleGenerator: RandomNumberGenerator {
    var seed: UInt64
    mutating func next() -> UInt64 {
        seed &+= 0x9E3779B97F4A7C15
        var value = seed
        value = (value ^ (value >> 30)) &* 0xBF58476D1CE4E5B9
        value = (value ^ (value >> 27)) &* 0x94D049BB133111EB
        return value ^ (value >> 31)
    }
}
