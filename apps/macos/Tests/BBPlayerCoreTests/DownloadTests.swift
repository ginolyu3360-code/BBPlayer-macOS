import XCTest
@testable import BBPlayerCore

private actor DownloadProvider: MediaSourceProvider {
    let url: URL
    private(set) var requests: [AudioQuality] = []
    init(url: URL) { self.url = url }
    func search(_ query: String, page: Int) async throws -> [Track] { [] }
    func resolve(_ track: Track) async throws -> ResolvedAudio {
        try await resolve(track, quality: .aac)
    }
    func resolve(_ track: Track, quality: AudioQuality) async throws -> ResolvedAudio {
        requests.append(quality)
        return ResolvedAudio(track: track.withPage(cid: 42, title: nil, duration: nil), url: url,
            measuredLoudness: -8, targetLoudness: -14,
            streamInfo: AudioStreamInfo(codec: "mp4a", quality: .aac, fallbackReason: "Fixture fallback"))
    }
    func chapters(for track: Track) async throws -> [Chapter] {
        try await Task.sleep(for: .milliseconds(100))
        return [Chapter(title: "Downloaded chapter", start: 0, end: 10)]
    }
}
final class DownloadTests: XCTestCase {
    @MainActor func testDisplayOrderPreservesQueueOrderWithinEachStatus() {
        let statuses: [DownloadStatus] = [.completed, .queued, .failed, .paused, .downloading, .failed, .downloading, .queued]
        let jobs = statuses.enumerated().map { index, status in
            var job = DownloadJob(track: Track(bvid: "fixture-\(index)", title: String(index)))
            job.status = status
            return job
        }
        XCTAssertEqual(DownloadManager.displayOrder(jobs).map { $0.track.title }, ["4", "6", "2", "5", "3", "1", "7", "0"])
        XCTAssertEqual(jobs.map(\.status), statuses)
    }

    func testRateAveragesNewBytesAndDropsToZeroWhenStalled() {
        var meter = TransferRate(start: 0)
        XCTAssertNil(meter.bytesPerSecond(at: 0))
        meter.record(1000, at: 1)
        meter.record(2000, at: 2)
        XCTAssertEqual(meter.bytesPerSecond(at: 2), 1500)
        XCTAssertEqual(meter.bytesPerSecond(at: 5), 0)
        meter.record(300, at: 6)
        XCTAssertEqual(meter.bytesPerSecond(at: 6), 75)
    }

    @MainActor func testResumeAllRetriesFailuresAndPausedJobs() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        let db = try LibraryDatabase(url: root.appendingPathComponent("db"))
        var failed = DownloadJob(track: Track(bvid: "retry", title: "Retry"))
        failed.status = .failed
        failed.error = "Offline"
        var paused = DownloadJob(track: Track(bvid: "pause", title: "Pause"))
        paused.status = .paused
        try db.saveState([failed, paused], key: "downloads")
        let provider = DownloadProvider(url: URL(string: "http://127.0.0.1:1/audio")!)
        let bulk = try DownloadManager(root: root.appendingPathComponent("downloads"), provider: provider, database: db)
        XCTAssertTrue(bulk.jobs.allSatisfy(\.canResume))
        bulk.resumeAll()
        bulk.resumeAll()
        XCTAssertTrue(bulk.jobs.allSatisfy { $0.status == .queued && $0.error == nil })
        for _ in 0..<100 {
            if bulk.jobs.allSatisfy({ $0.status == .failed }) { break }
            try await Task.sleep(for: .milliseconds(20))
        }
        let requests = await provider.requests
        XCTAssertEqual(requests.count, 2)
        XCTAssertTrue(bulk.jobs.allSatisfy { $0.status == .failed && $0.canResume })
        XCTAssertTrue(bulk.completedTracks.isEmpty)
    }

    @MainActor func testPauseAndResumeEntireQueueBeforeTransferBegins() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        let db = try LibraryDatabase(url: root.appendingPathComponent("db"))
        let provider = DownloadProvider(url: URL(string: "http://127.0.0.1:1/audio")!)
        let manager = try DownloadManager(root: root.appendingPathComponent("downloads"), provider: provider, database: db)
        manager.add((1...3).map { Track(bvid: "track\($0)", title: "Fixture", duration: 10) })
        manager.pauseAll()
        XCTAssertEqual(manager.jobs.map(\.status), Array(repeating: .paused, count: 3))
        manager.resumeAll()
        XCTAssertEqual(manager.jobs.map(\.status), Array(repeating: .queued, count: 3))
        manager.pauseAll()
        await Task.yield()
        XCTAssertEqual(manager.jobs.map(\.status), Array(repeating: .paused, count: 3))
    }
    @MainActor func testDownloadPauseResumeOfflineMetadataAndDeletion() async throws {
        let server = Process(), pipe = Pipe()
        server.executableURL = URL(fileURLWithPath: "/usr/bin/python3")
        server.arguments = ["-u", "-c", #"""
import http.server,time
payload=b'\x7f'*(1024*1024)
class Handler(http.server.BaseHTTPRequestHandler):
 def do_GET(self):
  bounds=self.headers.get('Range','bytes=0-').split('=')[1].split('-')
  start=int(bounds[0]); end=min(len(payload)-1,int(bounds[1]) if bounds[1] else len(payload)-1)
  self.send_response(206); self.send_header('Content-Range',f'bytes {start}-{end}/{len(payload)}'); self.send_header('Content-Length',str(end-start+1)); self.end_headers()
  try:
   for offset in range(start,end+1,32768):
    self.wfile.write(payload[offset:min(offset+32768,end+1)]); self.wfile.flush(); time.sleep(.03)
  except (BrokenPipeError,ConnectionResetError): pass
 def log_message(self,*args): pass
server=http.server.ThreadingHTTPServer(('127.0.0.1',0),Handler)
print(server.server_port,flush=True)
server.serve_forever()
"""#]
        server.standardOutput = pipe; server.standardError = FileHandle.nullDevice
        try server.run(); defer { server.terminate(); server.waitUntilExit() }
        let portData = pipe.fileHandleForReading.availableData
        let port = try XCTUnwrap(Int(String(decoding: portData, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines)))
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let db = try LibraryDatabase(url: root.appendingPathComponent("db"))
        let provider = DownloadProvider(url: URL(string: "http://127.0.0.1:\(port)/audio.m4a")!)
        let downloads = root.appendingPathComponent("downloads")
        let manager = try DownloadManager(root: downloads, provider: provider, database: db)
        let track = Track(bvid: "download", title: "Fixture", duration: 10)
        manager.add(track, quality: .lossless)
        for _ in 0..<100 { try await Task.sleep(for: .milliseconds(25)); if manager.jobs.first?.received ?? 0 > 0 { break } }
        XCTAssertGreaterThan(manager.bytesPerSecond(for: track.id) ?? 0, 0)
        manager.pause(track.id)
        XCTAssertNil(manager.bytesPerSecond(for: track.id))
        let saved = manager.jobs.first?.received ?? 0
        XCTAssertGreaterThan(saved, 0)
        XCTAssertLessThan(saved, 1_048_576)
        try await Task.sleep(for: .milliseconds(200))
        let reopened = try DownloadManager(root: downloads, provider: provider, database: db)
        reopened.resumeAll()
        for _ in 0..<150 { try await Task.sleep(for: .milliseconds(25)); if reopened.jobs.first?.status == .completed || reopened.jobs.first?.status == .failed { break } }
        XCTAssertEqual(reopened.jobs.first?.status, .completed, reopened.jobs.first?.error ?? "")
        let requests = await provider.requests
        XCTAssertEqual(requests, [.lossless, .lossless])
        let local = try XCTUnwrap(try db.state(URL.self, key: "download-file:" + track.id))
        XCTAssertEqual(try Data(contentsOf: local), Data(repeating: 0x7f, count: 1_048_576))
        let metadata = try XCTUnwrap(try db.state(OfflineAudioMetadata.self, key: "download-metadata:" + track.id))
        XCTAssertEqual(metadata.measuredLoudness, -8)
        XCTAssertEqual(metadata.track.cid, 42)
        XCTAssertEqual(metadata.streamInfo?.quality, .aac)
        XCTAssertEqual(metadata.streamInfo?.fallbackReason, "Fixture fallback")
        XCTAssertEqual(metadata.chapters.first?.title, "Downloaded chapter")
        XCTAssertEqual(reopened.completedTracks.map(\.id), [track.id])
        reopened.resumeAll()
        XCTAssertEqual(reopened.jobs.first?.status, .completed)
        reopened.remove(track.id)
        XCTAssertTrue(reopened.completedTracks.isEmpty)
        XCTAssertFalse(FileManager.default.fileExists(atPath: local.path))
        XCTAssertNil(try db.state(URL.self, key: "download-file:" + metadata.track.id))
        XCTAssertNil(try db.state(URL.self, key: "download-file:" + track.id))
        XCTAssertTrue(reopened.jobs.isEmpty)
    }
}
