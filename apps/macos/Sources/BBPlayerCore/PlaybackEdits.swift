import Foundation

extension PlaybackSnapshot {
    public var duplicateIndices: IndexSet {
        guard queue.indices.contains(index) else { return [] }
        var seen = Set([queue[index].id])
        var duplicates = IndexSet()
        for i in queue.indices where i != index {
            if !seen.insert(queue[i].id).inserted { duplicates.insert(i) }
        }
        return duplicates
    }
}

extension LyricDocument {
    public func loopRange(at i: Int, globalOffset: Double, duration: Double) -> Range<Double>? {
        guard lines.indices.contains(i) else { return nil }
        let line = lines[i]
        let next = lines.indices.contains(i + 1) ? lines[i + 1].start : Double.infinity
        let end = line.end > line.start ? min(next, line.end) : next
        let lower = max(0, line.start - offset - globalOffset)
        let upper = min(duration > 0 ? duration : .infinity, end - offset - globalOffset)
        guard lower.isFinite, upper.isFinite, upper - lower >= 0.25 else { return nil }
        return lower..<upper
    }

    public func shiftingLine(_ i: Int, by seconds: Double) -> LyricDocument? {
        guard lines.indices.contains(i), seconds.isFinite else { return nil }
        var result = self
        let start = lines[i].start + seconds
        guard start >= 0, i == 0 || start > lines[i - 1].start,
              i + 1 == lines.count || start < lines[i + 1].start else { return nil }
        result.lines[i].start = start
        if lines[i].end > lines[i].start {
            result.lines[i].end += seconds
        }
        for w in lines[i].words.indices {
            result.lines[i].words[w].start += seconds
            result.lines[i].words[w].end += seconds
        }
        return result
    }
}
