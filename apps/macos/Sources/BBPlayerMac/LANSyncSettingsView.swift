import AppKit
import BBPlayerCore
import CoreImage.CIFilterBuiltins
import Observation
import SwiftUI

@MainActor @Observable final class LANSyncController {
    @ObservationIgnored private weak var model: AppModel?
    @ObservationIgnored private var server: LANSyncServer?
    @ObservationIgnored private var generation = UUID()
    @ObservationIgnored private var cloudTask: Task<Void, Never>?
    @ObservationIgnored private var cloudSession: CloudSyncSession?
    @ObservationIgnored private var cloudGeneration = UUID()
    @ObservationIgnored private let defaults: UserDefaults
    @ObservationIgnored private let readCloud: (Bool) throws -> String?
    @ObservationIgnored private let writeCloud: (String) throws -> Void
    @ObservationIgnored private let deleteCloud: () throws -> Void
    @ObservationIgnored private let cloudTransport: (CloudSyncProfile, CloudSyncRequest) async throws -> LANSyncResponse
    @ObservationIgnored private var cloudWakeRequested = false
    var cloudConfigured = false
    var cloudBusy = false
    var cloudBlocked = false
    var cloudEndpoint = ""
    var cloudRealm = ""
    var cloudEnabled = false
    var cloudStatus = "尚未配置"
    var actorID: String { model?.sync?.actor ?? "" }
    var historicalActors: [String] {
        guard let engine = model?.sync, let revisions = try? engine.revision() else { return [] }
        return revisions.keys.filter { $0 != engine.actor }.sorted()
    }
    var enabled = false
    var status = "尚未启用"
    var endpoints: [String] = []
    var endpoint = ""
    var invitation = ""
    var peers: [LANPeer] = []
    var conflicts: [SyncConflict] = []
    init(model: AppModel, defaults: UserDefaults = .standard,
         readCloud: @escaping (Bool) throws -> String? = { try CredentialStore.read("bbplayer-cloud-sync-v1", allowInteraction: $0) },
         writeCloud: @escaping (String) throws -> Void = { try CredentialStore.write($0, account: "bbplayer-cloud-sync-v1") },
         deleteCloud: @escaping () throws -> Void = { try CredentialStore.delete("bbplayer-cloud-sync-v1") },
         cloudTransport: @escaping (CloudSyncProfile, CloudSyncRequest) async throws -> LANSyncResponse = CloudSyncTransport.exchange) {
        self.model = model
        self.defaults = defaults
        self.readCloud = readCloud; self.writeCloud = writeCloud; self.deleteCloud = deleteCloud
        self.cloudTransport = cloudTransport
        cloudConfigured = defaults.bool(forKey: "cloud-sync-configured") || defaults.bool(forKey: "cloud-sync-enabled")
        if cloudConfigured { cloudStatus = "已有云端配置，等待启动或手动恢复" }
    }
    func enable(allowInteraction: Bool = true) {
        guard let model, !model.isRestoringLibrary, !cloudConfigured else { return }
        do {
            guard let engine = model.sync else { throw APIError.unavailable("资料库恢复后同步已暂停。请先确认以当前 Mac 数据重新建立同步。") }
            let identity = try LANIdentity.loadOrCreate(allowInteraction: allowInteraction), pairing = try LANPairingStore.persistent(allowInteraction: allowInteraction)
            let next = LANSyncServer(identity: identity, pairing: pairing, library: model.database, engine: engine, onChange: { [weak self] in Task { @MainActor in self?.refreshLibrary() } })
            let generation = UUID(); self.generation = generation
            try next.start { [weak self] port, error in Task { @MainActor in
                guard let self, self.enabled, self.generation == generation else { return }
                if let port {
                    self.endpoints = LANNetwork.endpoints(port: port)
                    self.endpoint = self.endpoints.first ?? ""
                    self.status = self.endpoint.isEmpty ? "已启动，但未找到局域网地址；请连接 Wi-Fi 或热点" : "等待已配对设备连接"
                } else if let error { self.status = error }
            } }
            server?.stop(); server = next; enabled = true
            defaults.set(true, forKey: "lan-sync-enabled")
            refreshLibrary()
        } catch { status = error.localizedDescription; enabled = false }
    }
    func stop() {
        generation = UUID()
        server?.stop(); server = nil; enabled = false; invitation = ""; endpoints = []; endpoint = ""; status = "已停止局域网连接"
        defaults.set(false, forKey: "lan-sync-enabled")
    }
    func connectCloud(endpoint: String, realm: String, token: String) throws {
        guard let model, let engine = model.sync, !model.isRestoringLibrary, !enabled, !cloudConfigured else {
            throw CloudSyncError.invalidProfile
        }
        let profile = try CloudSyncProfile(endpoint: endpoint, serverID: realm, actor: engine.actor, token: token)
        // A separate transport never resets stable identities or replaces local data.
        try model.backups.export(to: model.backups.directory.appendingPathComponent("pre-cloud-" + UUID().uuidString + ".bbbackup"))
        let encoded = try JSONEncoder().encode(profile)
        try writeCloud(String(decoding: encoded, as: UTF8.self))
        try beginCloud(profile: profile, engine: engine)
    }
    func resumeCloud(allowInteraction: Bool = false) {
        guard cloudConfigured, !cloudEnabled, !enabled, let model, !model.isRestoringLibrary else { return }
        guard allowInteraction || defaults.bool(forKey: "cloud-sync-enabled") else { return }
        guard let engine = model.sync else {
            cloudStatus = "资料库已恢复，同步已暂停。请先断开旧配置，再明确建立新基准。"
            cloudBlocked = true
            return
        }
        do {
            guard let raw = try readCloud(allowInteraction) else { throw CloudSyncError.invalidProfile }
            let profile = try JSONDecoder().decode(CloudSyncProfile.self, from: Data(raw.utf8))
            try beginCloud(profile: profile, engine: engine)
        } catch {
            cloudStatus = "云同步配置无法读取或身份已改变。可手动重试，或清除旧配置。"
            cloudBlocked = true
        }
    }
    private func beginCloud(profile: CloudSyncProfile, engine: SyncEngine) throws {
        cloudSession = try CloudSyncSession(profile: profile, engine: engine)
        cloudConfigured = true; cloudEnabled = true; cloudBlocked = false
        cloudEndpoint = profile.endpoint.absoluteString; cloudRealm = profile.serverID
        defaults.set(true, forKey: "cloud-sync-configured")
        defaults.set(true, forKey: "cloud-sync-enabled")
        cloudStatus = "等待云端同步"
        refreshLibrary()
        scheduleCloud()
    }
    private func cancelCloudTask() {
        cloudGeneration = UUID()
        cloudTask?.cancel(); cloudTask = nil; cloudBusy = false; cloudWakeRequested = false
    }
    func stopCloud(forget: Bool = false) {
        cancelCloudTask(); cloudSession = nil; cloudEnabled = false; cloudBlocked = false
        defaults.set(false, forKey: "cloud-sync-enabled")
        if cloudConfigured {
            defaults.set(true, forKey: "cloud-sync-configured")
            cloudStatus = "云端同步已暂停，配置保留"
        }
        if forget {
            do {
                try deleteCloud()
                cloudConfigured = false; cloudEndpoint = ""; cloudRealm = ""
                defaults.set(false, forKey: "cloud-sync-configured")
                cloudStatus = "已断开云端同步（服务端授权需另行撤销）"
            } catch {
                cloudConfigured = true
                defaults.set(true, forKey: "cloud-sync-configured")
                cloudStatus = "已停止同步，但未能清除钥匙串配置；请再次尝试断开。"
                cloudBlocked = true
            }
        }
    }
    /// Explicit user request wakes a sleeping poller, but never overlaps an active exchange.
    func syncCloudNow() {
        guard cloudEnabled else { resumeCloud(allowInteraction: true); return }
        cloudBlocked = false
        if cloudBusy { cloudWakeRequested = true; return }
        cancelCloudTask()
        scheduleCloud()
    }
    func shutdown() {
        cancelCloudTask()
        cloudSession = nil; cloudEnabled = false
        generation = UUID(); server?.stop(); server = nil; enabled = false
    }
    func scheduleCloud() {
        guard cloudTask == nil, let session = cloudSession, cloudEnabled, !cloudBlocked else { return }
        let generation = cloudGeneration
        cloudTask = Task { [weak self] in
            defer {
                if let self, self.cloudGeneration == generation { self.cloudTask = nil; self.cloudBusy = false }
            }
            while !Task.isCancelled, let self, self.cloudGeneration == generation {
                do {
                    self.cloudBusy = true
                    self.cloudStatus = "正在同步"
                    let more = try await session.step(transport: self.cloudTransport)
                    guard !Task.isCancelled, self.cloudGeneration == generation else { return }
                    self.cloudBusy = false
                    if session.didReceive { self.refreshLibrary() }
                    else { self.conflicts = (try? self.model?.sync?.conflicts()) ?? [] }
                    self.cloudStatus = more ? "仍有待同步记录" : "已同步"
                    if self.cloudWakeRequested { self.cloudWakeRequested = false; continue }
                    if more { try await Task.sleep(for: .seconds(2)) }
                    else {
                        let snapshot = try session.revisionSnapshot()
                        for _ in 0..<15 {
                            try await Task.sleep(for: .seconds(2))
                            if try session.revisionSnapshot() != snapshot { break }
                        }
                    }
                } catch {
                    guard !Task.isCancelled, self.cloudGeneration == generation else { return }
                    self.cloudBusy = false
                    self.cloudStatus = (error as? CloudSyncError)?.localizedDescription ?? "暂时无法连接云同步服务，本地资料保留。"
                    if let failure = error as? CloudSyncError {
                        switch failure {
                        case .rejected(401), .rejected(409), .rejected(400), .invalidProfile, .invalidResponse, .missingDependencies, .responseTooLarge:
                            self.cloudBlocked = true
                            return
                        default: break
                        }
                    }
                    if self.cloudWakeRequested { self.cloudWakeRequested = false; continue }
                    try? await Task.sleep(for: .seconds(30))
                }
            }
        }
    }
    func pair() {
        guard let server, !endpoint.isEmpty else { return }
        do {
            let secret = try server.pairing.begin()
            let payload: [String: Any] = ["version": 1, "serverID": server.identity.deviceID, "endpoint": endpoint, "pin": server.identity.fingerprint, "secret": secret]
            let data = try JSONSerialization.data(withJSONObject: payload, options: [.sortedKeys])
            let code = data.base64EncodedString().replacingOccurrences(of: "+", with: "-").replacingOccurrences(of: "/", with: "_").replacingOccurrences(of: "=", with: "")
            invitation = "bbplayer-personal://settings/lan-sync?pair=" + code
            status = "配对码 5 分钟内有效，只能使用一次"
        } catch { status = error.localizedDescription }
    }
    func revoke(_ peer: LANPeer) {
        do { try server?.pairing.revoke(peer.id); peers = server?.pairing.list() ?? []; status = "该设备的连接权限已撤销" }
        catch { status = error.localizedDescription }
    }
    func rebaseline() {
        guard let model, !model.isRestoringLibrary, !cloudConfigured else { return }
        do {
            try model.backups.export(to: model.backups.directory.appendingPathComponent("pre-rebaseline-" + UUID().uuidString + ".bbbackup"))
            stopCloud()
            stop()
            try LANPairingStore.persistent().revokeAll()
            model.sync = try SyncEngine.rebaseline(library: model.database)
            refreshLibrary()
            status = "已建立新的本地基准，请按需启用局域网或由管理员配置新的云端身份。"
        } catch { status = error.localizedDescription }
    }
    func resolve(_ conflict: SyncConflict, variant: SyncOperation) {
        do { try model?.sync?.resolve(conflict, choosing: variant.id); refreshLibrary(); if cloudEnabled && !cloudBlocked { syncCloudNow() } }
        catch { if cloudConfigured { cloudStatus = error.localizedDescription } else { status = error.localizedDescription } }
    }
    func refreshLibrary() {
        guard let model, !model.isRestoringLibrary else { return }
        peers = server?.pairing.list() ?? []
        conflicts = (try? model.sync?.conflicts()) ?? []
        model.localPlaylists = (try? model.database.playlists()) ?? []
        if model.openedPlaylist != nil { model.loadSection() }
    }
}

struct LANSyncSettingsView: View {
    @Bindable var model: AppModel
    @State private var confirmBaseline = false
    @State private var cloudEndpoint = ""
    @State private var cloudRealm = ""
    @State private var cloudToken = ""
    @State private var cloudConfigurationError = ""
    var body: some View {
        @Bindable var connection = model.lan
        Section("设备间同步") {
            Toggle("允许已配对设备通过局域网连接", isOn: Binding(get: { connection.enabled }, set: { $0 ? connection.enable() : connection.stop() }))
            .disabled(connection.cloudConfigured || model.isRestoringLibrary)
            Text("仅同步本地歌单中的网络歌曲、应用内喜欢和手动选择的歌词。原始音频、下载、历史、播放进度、设置和登录信息保留在各设备。").font(.caption).foregroundStyle(.secondary)
            Text(connection.status).font(.callout)
            if connection.enabled {
                if connection.endpoints.count > 1 { Picker("连接地址", selection: $connection.endpoint) { ForEach(connection.endpoints, id: \.self) { Text($0).tag($0) } }.onChange(of: connection.endpoint) { _, _ in connection.invitation = "" } }
                Button("生成新配对码") { connection.pair() }.disabled(connection.endpoint.isEmpty)
                if !connection.invitation.isEmpty {
                    if let image = qr(connection.invitation) { Image(nsImage: image).interpolation(.none).resizable().frame(width: 220, height: 220).accessibilityLabel("设备配对二维码") }
                    Text("用手机系统相机扫描；也可将下面的配对内容粘贴到手机的设备同步页面。请只交给自己的设备。").font(.caption)
                    Text(connection.invitation).font(.system(.caption, design: .monospaced)).textSelection(.enabled).lineLimit(3)
                    Button("复制配对内容") { NSPasteboard.general.clearContents(); NSPasteboard.general.setString(connection.invitation, forType: .string) }
                }
                ForEach(connection.peers) { peer in HStack { Text("已配对设备 · " + peer.pairedAt.formatted(date: .abbreviated, time: .shortened)); Spacer(); Button("撤销连接") { connection.revoke(peer) } } }
                Button("刷新连接与冲突") { connection.refreshLibrary() }
            }
            Divider()
            Text("云端同步").font(.headline)
            Text("使用已配置的 HTTPS 服务器。保留当前资料库；不会自动生成凭据或替换本地歌单。先停止局域网同步，首次连接前会备份。").font(.caption).foregroundStyle(.secondary)
            Text("设备同步身份").font(.caption)
            Text(connection.actorID).font(.system(.caption, design: .monospaced)).textSelection(.enabled)
            if !connection.historicalActors.isEmpty {
                Text("既有同步来源（仅首次迁移时使用）").font(.caption)
                Text(connection.historicalActors.joined(separator: "\n")).font(.system(.caption, design: .monospaced)).textSelection(.enabled)
            }
            Text(connection.cloudStatus).font(.callout)
            if connection.cloudConfigured {
                if !connection.cloudEndpoint.isEmpty {
                    Text(connection.cloudEndpoint).font(.caption).textSelection(.enabled)
                    Text("资料库：" + connection.cloudRealm).font(.caption).textSelection(.enabled)
                }
                HStack {
                    Button(connection.cloudBlocked || !connection.cloudEnabled ? "重试云端同步" : "立即同步") { connection.syncCloudNow() }
                        .disabled(connection.cloudBusy || model.isRestoringLibrary || connection.actorID.isEmpty)
                    Button("断开并清除配置") { connection.stopCloud(forget: true) }
                        .disabled(model.isRestoringLibrary)
                }
                if connection.cloudBusy { ProgressView().controlSize(.small) }
                if connection.cloudBlocked { Text("自动重试已暂停。请检查服务器配置、设备权限及资料库基准，再手动重试；不会自动重建资料库。").font(.caption).foregroundStyle(.secondary) }

            } else {
                TextField("HTTPS 服务器地址", text: $cloudEndpoint)
                TextField("服务器资料库 ID", text: $cloudRealm)
                SecureField("设备访问令牌", text: $cloudToken)
                Button("备份并连接云端") {
                    do {
                        try connection.connectCloud(endpoint: cloudEndpoint.trimmingCharacters(in: .whitespacesAndNewlines), realm: cloudRealm.trimmingCharacters(in: .whitespacesAndNewlines), token: cloudToken)
                        cloudToken = ""; cloudConfigurationError = ""
                    } catch { cloudConfigurationError = error.localizedDescription }
                }.disabled(connection.enabled || model.isRestoringLibrary || connection.actorID.isEmpty || cloudEndpoint.isEmpty || cloudRealm.isEmpty || cloudToken.isEmpty)
                if !cloudConfigurationError.isEmpty { Text(cloudConfigurationError).foregroundStyle(.secondary) }
            }
            ForEach(Array(connection.conflicts.enumerated()), id: \.offset) { _, conflict in
                VStack(alignment: .leading, spacing: 8) {
                    Text("需要选择：" + fieldName(conflict.field)).fontWeight(.medium)
                    ForEach(conflict.variants, id: \.id) { variant in Button(description(variant)) { connection.resolve(conflict, variant: variant) }.disabled(model.isRestoringLibrary || connection.cloudBusy) }
                }.padding(.vertical, 6)
            }
            Button("以当前 Mac 资料库重新建立同步") { confirmBaseline = true }.disabled(connection.cloudConfigured || model.isRestoringLibrary)
                .alert("重新建立设备同步？", isPresented: $confirmBaseline) {
                    Button("取消", role: .cancel) {}
                    Button("确认重新建立") { connection.rebaseline() }
                } message: { Text("先创建保护备份，撤销已有局域网配对并以当前资料库为新基准。不会自动连接服务器或启动局域网。旧云端资料库需管理员协调迁移；音频文件和历史不受影响。") }
        }
    }
    private func fieldName(_ field: String) -> String {
        if field.hasPrefix("entry-delete/edit:") { return "歌曲删除与修改" }
        if field.hasPrefix("entry:") { return "歌单歌曲" }
        return ["title":"歌单标题", "order":"歌曲顺序", "source":"播放来源", "liked":"喜欢状态", "lyrics":"歌词", "deleted":"歌单删除", "delete/edit":"歌单删除与修改"][field] ?? "资料修改"
    }
    private func description(_ operation: SyncOperation) -> String {
        if let text = operation.value.text { return "保留标题：" + text }
        if let source = operation.value.source { return "使用来源：" + source.track.title }
        if let lyrics = operation.value.lyrics { return "保留这份歌词（\(lyrics.lines.count) 行，偏移 \(lyrics.offset) 秒）" }
        if let order = operation.value.order { return "采用此顺序（\(order.count) 首）· " + String(operation.id.suffix(6)) }
        if let flag = operation.value.flag { return operation.field == "deleted" ? (flag ? "确认删除歌单" : "保留歌单") : (flag ? "保留这项修改" : "确认移除") }
        return "选择这项修改"
    }
    private func qr(_ value: String) -> NSImage? {
        let filter = CIFilter.qrCodeGenerator(); filter.message = Data(value.utf8)
        guard let output = filter.outputImage?.transformed(by: CGAffineTransform(scaleX: 8, y: 8)), let image = CIContext().createCGImage(output, from: output.extent) else { return nil }
        return NSImage(cgImage: image, size: NSSize(width: image.width, height: image.height))
    }
}
