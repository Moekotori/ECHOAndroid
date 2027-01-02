import Foundation

/// The order is a permutation of queue occurrences. Identical songs keep independent positions.
struct IosShuffleOrder {
    private var route: [UUID] = []
    private(set) var revision = 0
    private(set) var indices: [Int] = []
    private(set) var position = 0

    mutating func refresh(_ ids: [UUID], at current: Int, next: UUID? = nil) {
        guard ids.indices.contains(current) else { reset(); return }
        let lookup = Dictionary(uniqueKeysWithValues: ids.enumerated().map { ($0.element, $0.offset) })
        let known = Set(route)
        var updated = route.filter { lookup[$0] != nil }
        let additions = ids.filter { !known.contains($0) && $0 != ids[current] }
        if !known.contains(ids[current]) { updated.insert(ids[current], at: 0) }
        updated.append(contentsOf: additions.shuffled())
        if let next, next != ids[current], lookup[next] != nil {
            updated.removeAll { $0 == next }
            if let slot = updated.firstIndex(of: ids[current]) { updated.insert(next, at: slot + 1) }
        }
        let order = updated.compactMap { lookup[$0] }
        if route != updated || indices != order { revision += 1 }
        route = updated
        indices = order
        position = order.firstIndex(of: current) ?? 0
    }

    mutating func reshuffle(_ ids: [UUID], at current: Int) {
        let previous = route
        reset()
        refresh(ids, at: current)
        if route.count > 2, route == previous {
            route.swapAt(1, 2)
            indices.swapAt(1, 2)
        }
    }

    mutating func reset() {
        route.removeAll()
        indices.removeAll()
        position = 0
        revision += 1
    }

    func neighbor(_ delta: Int, wrap: Bool) -> Int? {
        guard !indices.isEmpty else { return nil }
        let slot = position + (delta > 0 ? 1 : -1)
        if indices.indices.contains(slot) { return indices[slot] }
        return wrap ? (delta > 0 ? indices.first : indices.last) : nil
    }
}
