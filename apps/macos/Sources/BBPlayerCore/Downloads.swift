import Foundation
import Observation

public enum DownloadStatus: String, Codable, Sendable { case queued, downloading, paused, completed, failed }
public struct DownloadJob: Codable, Identifiable, Sendable {
    public var id: String { track.id }
    public var track: Track
    public var status: DownloadStatus = .queued
    public var received: Int64 = 0
    public var total: Int64 = 0
    public var metadata: OfflineAudioMetadata?
    public var canonicalID: String?
    public var remotePath: String?
    public var requestedQuality: AudioQuality?
    public var error: String?
    public var canResume: Bool { status == .paused || status == .failed }
    public var fraction: Double { total > 0 ? Double(received) / Double(total) : 0 }
    public init(track: Track, quality: AudioQuality? = nil) {
        self.track = track
        requestedQuality = quality
    }
}

// A short moving average of newly written bytes, independent of the resumed file size.
struct TransferRate {
    private var samples: [(time: TimeInterval, bytes: Int64)]
    init(start: TimeInterval) { samples = [(start, 0)] }

    mutating func record(_ bytes: Int64, at time: TimeInterval) {
        let previous = samples.last!
        if samples.count > 1 && time - previous.time < 0.2 {
            samples[samples.count - 1].bytes += bytes
        } else {
            samples.append((time, previous.bytes + bytes))
        }
        while samples.count > 2 && samples[1].time <= time - 3 { samples.removeFirst() }
    }

    func bytesPerSecond(at time: TimeInterval) -> Int64? {
        guard samples.count > 1, let first = samples.first, let last = samples.last else { return nil }
        guard time - last.time < 3 else { return 0 }
        return Int64(Double(last.bytes - first.bytes) / max(0.05, time - first.time))
    }
}

@MainActor @Observable public final class DownloadManager {
    private var rates: [String: TransferRate] = [:]

    public func bytesPerSecond(for id: String) -> Int64? {
        rates[id]?.bytesPerSecond(at: ProcessInfo.processInfo.systemUptime)
    }

    public static func displayOrder(_ jobs: [DownloadJob]) -> [DownloadJob] {
        let groups = Dictionary(grouping: jobs, by: \.status)
        return [DownloadStatus.downloading, .failed, .paused, .queued, .completed].flatMap { groups[$0] ?? [] }
    }

    public private(set) var completedTracks: [Track] = []
    public private(set) var jobs: [DownloadJob] = []
    public private(set) var errorMessage: String?
    @ObservationIgnored private let root: URL
    @ObservationIgnored private let provider: any MediaSourceProvider
    @ObservationIgnored private let database: LibraryDatabase
    @ObservationIgnored private var tasks: [String: Task<Void, Never>] = [:]
    public init(root: URL, provider: any MediaSourceProvider, database: LibraryDatabase) throws {
        self.root = root; self.provider = provider; self.database = database
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        jobs = (try database.state([DownloadJob].self, key: "downloads")) ?? []
        for index in jobs.indices {
            let destination = file(jobs[index].id, ext: "m4a")
            if FileManager.default.fileExists(atPath: destination.path), jobs[index].total > 0,
               Int64((try destination.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0) == jobs[index].total {
                jobs[index].status = .completed
                for id in Set([jobs[index].id, jobs[index].canonicalID].compactMap({ $0 })) {
                    try database.saveState(destination, key: "download-file:" + id)
                    if let metadata = jobs[index].metadata { try database.saveState(metadata, key: "download-metadata:" + id) }
                }
            } else if jobs[index].status == .downloading || jobs[index].status == .queued || jobs[index].status == .completed { jobs[index].status = .paused }
        }
        refreshCompletedTracks()
        persist()
    }
    private func refreshCompletedTracks() {
        completedTracks = jobs.compactMap { $0.status == .completed ? $0.track : nil }
    }
    public func add(_ track: Track, quality: AudioQuality = .aac) {
        add([track], quality: quality)
    }
    public func add(_ tracks: [Track], quality: AudioQuality = .aac) {
        var seen = Set(jobs.map(\.id))
        let additions = tracks.filter { seen.insert($0.id).inserted }
        guard !additions.isEmpty else { return }
        jobs.append(contentsOf: additions.map { DownloadJob(track: $0, quality: quality) }); persist(); schedule()
    }
    public func pause(_ id: String) {
        guard let index = jobs.firstIndex(where: { $0.id == id }),
              jobs[index].status == .queued || jobs[index].status == .downloading else { return }
        jobs[index].status = .paused; rates[id] = nil; tasks[id]?.cancel(); persist()
    }
    public func resume(_ id: String) {
        guard let index = jobs.firstIndex(where: { $0.id == id }),
              jobs[index].canResume else { return }
        jobs[index].status = .queued; jobs[index].error = nil; persist(); schedule()
    }
    public func remove(_ id: String) {
        rates[id] = nil
        tasks[id]?.cancel()
        guard let job = jobs.first(where: { $0.id == id }) else { return }
        do {
            for ext in ["part", "m4a"] { let url = file(id, ext: ext); if FileManager.default.fileExists(atPath: url.path) { try FileManager.default.removeItem(at: url) } }
            for keyID in Set([job.track.id, job.canonicalID].compactMap({ $0 })) {
                try database.removeState(key: "download-file:" + keyID)
                try database.removeState(key: "download-metadata:" + keyID)
            }
            jobs.removeAll { $0.id == id }; refreshCompletedTracks(); persist()
        } catch { errorMessage = "删除下载失败：\(error.localizedDescription)" }
    }
    public func pauseAll() {
        rates.removeAll()
        for index in jobs.indices where jobs[index].status == .downloading || jobs[index].status == .queued {
            jobs[index].status = .paused
            tasks[jobs[index].id]?.cancel()
        }
        persist()
    }
    public func resumeAll() {
        for index in jobs.indices where jobs[index].canResume {
            jobs[index].status = .queued
            jobs[index].error = nil
        }
        persist()
        schedule()
    }
    public func localURL(for track: Track) -> URL? {
        let url = file(track.id, ext: "m4a")
        return FileManager.default.fileExists(atPath: url.path) ? url : nil
    }
    private func file(_ id: String, ext: String) -> URL { root.appendingPathComponent(WBI.md5(Data(id.utf8)) + "." + ext) }
    private func persist() { do { try database.saveState(jobs, key: "downloads") } catch { errorMessage = "保存下载任务失败：\(error.localizedDescription)" } }
    private func schedule() {
        for job in jobs where tasks.count < 2 && job.status == .queued && tasks[job.id] == nil {
            let id = job.id
            tasks[id] = Task { [weak self] in
                guard let self else { return }
                defer { rates[id] = nil; tasks.removeValue(forKey: id); schedule() }
                do {
                    try Task.checkCancellation()
                    guard let index = jobs.firstIndex(where: { $0.id == id }) else { return }
                    jobs[index].status = .downloading
                    let source = try await provider.resolve(job.track, quality: job.requestedQuality ?? .aac)
                    async let extraChapters = provider.chapters(for: source.track)
                    try Task.checkCancellation()
                    guard let index = jobs.firstIndex(where: { $0.id == id }) else { return }
                    let partial = file(id, ext: "part")
                    if jobs[index].remotePath != source.url.path ||
                        jobs[index].metadata?.streamInfo?.quality != source.streamInfo?.quality {
                        if FileManager.default.fileExists(atPath: partial.path) { try FileManager.default.removeItem(at: partial) }
                        jobs[index].received = 0
                        jobs[index].total = 0
                    }
                    jobs[index].remotePath = source.url.path
                    jobs[index].canonicalID = source.track.id
                    jobs[index].metadata = OfflineAudioMetadata(source: source)
                    if !FileManager.default.fileExists(atPath: partial.path) { FileManager.default.createFile(atPath: partial.path, contents: nil) }
                    let handle = try FileHandle(forWritingTo: partial)
                    defer { try? handle.close() }
                    var received = Int64(try handle.seekToEnd())
                    jobs[index].received = received
                    rates[id] = TransferRate(start: ProcessInfo.processInfo.systemUptime)
                    while true {
                        try Task.checkCancellation()
                        guard let index = jobs.firstIndex(where: { $0.id == id }) else { return }
                        if jobs[index].total > 0, received >= jobs[index].total { break }
                        let chunk = try await HTTPRange.fetch(url: source.url, headers: source.headers, offset: received, length: 262_144)
                        try Task.checkCancellation()
                        guard let index = jobs.firstIndex(where: { $0.id == id }) else { return }
                        try handle.write(contentsOf: chunk.data)
                        try handle.synchronize()
                        rates[id]?.record(Int64(chunk.data.count), at: ProcessInfo.processInfo.systemUptime)
                        received += Int64(chunk.data.count)
                        jobs[index].received = received; jobs[index].total = chunk.total; persist()
                        if received >= chunk.total { break }
                    }
                    let chapters = try? await extraChapters
                    try Task.checkCancellation()
                    guard let index = jobs.firstIndex(where: { $0.id == id }) else { return }
                    let destination = file(id, ext: "m4a")
                    if FileManager.default.fileExists(atPath: destination.path) { try FileManager.default.removeItem(at: destination) }
                    try FileManager.default.moveItem(at: partial, to: destination)
                    try database.saveState(destination, key: "download-file:" + id)
                    try database.saveState(destination, key: "download-file:" + source.track.id)
                    var completeSource = source
                    if let chapters, !chapters.isEmpty { completeSource.chapters = chapters }
                    try Task.checkCancellation()
                    let metadata = OfflineAudioMetadata(source: completeSource)
                    jobs[index].metadata = metadata
                    try database.saveState(metadata, key: "download-metadata:" + id)
                    try database.saveState(metadata, key: "download-metadata:" + source.track.id)
                    jobs[index].status = .completed; jobs[index].error = nil
                    refreshCompletedTracks(); persist()
                } catch is CancellationError { persist() }
                catch {
                    if !Task.isCancelled, let index = jobs.firstIndex(where: { $0.id == id }), jobs[index].status != .paused {
                        jobs[index].status = .failed; jobs[index].error = error.localizedDescription
                    }
                    persist()
                }
            }
        }
    }
}
