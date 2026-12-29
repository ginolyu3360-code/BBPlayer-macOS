import Foundation

struct ActionHistory: Codable {
    static let key = "quick-action-history-v1"
    var uses: [String] = []
    var pins: [String] = []
    var recipes: [CommandRecipe]?
    var aliases: [String: String]?

    func recent(from actions: [QuickAction]) -> [QuickAction] {
        var seen = Set<String>()
        return Array(uses.compactMap { id in
            guard seen.insert(id).inserted else { return nil as QuickAction? }
            return actions.first { $0.id == id }
        }.prefix(10))
    }

    init() {}
    init(data: Data) {
        self = (try? JSONDecoder().decode(Self.self, from: data)) ?? Self()
    }
    var data: Data { (try? JSONEncoder().encode(self)) ?? Data() }

    mutating func record(_ id: String) {
        uses.insert(id, at: 0)
        uses = Array(uses.prefix(50))
    }

    mutating func togglePin(_ id: String) {
        if pins.contains(id) { pins.removeAll { $0 == id } }
        else { pins.insert(id, at: 0) }
    }

    func rank(_ id: String) -> Int {
        if let pin = pins.firstIndex(of: id) { return 10000 - pin }
        guard let recent = uses.firstIndex(of: id) else { return 0 }
        let frequency = uses.filter { $0 == id }.count
        return (recent < 10 ? 50 - 5 * recent : 0) + min(frequency, 10) * 3
    }

    func badge(_ id: String) -> String? {
        if pins.contains(id) { return "固定" }
        if uses.filter({ $0 == id }).count >= 3 { return "常用" }
        return uses.prefix(10).contains(id) ? "最近" : nil
    }

    static func matchLevel(_ query: String, title: String, aliases: String) -> Int? {
        if query.isEmpty { return 0 }
        if title.localizedCaseInsensitiveCompare(query) == .orderedSame { return 0 }
        if QuickAction.matches(query, in: title) { return 1 }
        if QuickAction.matches(query, in: title + " " + aliases) { return 2 }
        let candidates = [title.lowercased()] + aliases.lowercased().split(separator: " ").map(String.init)
        for term in query.lowercased().split(whereSeparator: \.isWhitespace) {
            guard candidates.contains(where: { candidate in
                var remaining = candidate[...]
                for character in term {
                    guard let index = remaining.firstIndex(of: character) else { return false }
                    remaining = remaining[remaining.index(after: index)...]
                }
                return true
            }) else { return nil }
        }
        return 3
    }
}
