import Foundation

private actor FakeStore {
    enum Mode { case normal, wrongPath, denied, waitForCancel }
    var mode: Mode = .normal
    var received: [[String: Any]] = []
    var cancelled: [String] = []
    var pending: CheckedContinuation<String, Never>?
    var entered: [CheckedContinuation<Void, Never>] = []
    let fixture: URL

    init(fixture: URL) { self.fixture = fixture }
    func configure(_ mode: Mode) { self.mode = mode }
    func waitUntilEntered() async {
        if pending != nil { return }
        await withCheckedContinuation { entered.append($0) }
    }
    func cancel(_ id: String) {
        cancelled.append(id)
        guard received.last?["operationID"] as? String == id else { return }
        pending?.resume(returning: "{\"ok\":false,\"code\":\"cancelled\"}")
        pending = nil
    }
    func send(_ text: String) async -> String {
        let request = try! JSONSerialization.jsonObject(with: Data(text.utf8)) as! [String: Any]
        received.append(request)
        let action = request["action"] as! String
        if action == "status" { return "{\"ok\":true,\"code\":\"no_account\"}" }
        if action == "login" {
            return "{\"ok\":false,\"code\":\"auth_code_required\"}"
        }
        precondition(action == "download")
        if mode == .denied { return "{\"ok\":false,\"code\":\"app_not_owned\"}" }
        if mode == .waitForCancel {
            return await withCheckedContinuation { continuation in
                pending = continuation
                entered.forEach { $0.resume() }
                entered = []
            }
        }
        let path = request["outputPath"] as! String
        try! FileManager.default.copyItem(at: fixture, to: URL(fileURLWithPath: path))
        let output = mode == .wrongPath ? "/unowned.ipa" : path
        let result: [String: Any] = ["ok": true, "code": "ok", "path": output]
        return String(data: try! JSONSerialization.data(withJSONObject: result), encoding: .utf8)!
    }
}

@main
private struct StoreBackupClientTests {
    static func main() async throws {
        let files = FileManager.default
        let root = files.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? files.removeItem(at: root) }
        let stage = root.appendingPathComponent("transfer")
        try files.createDirectory(at: stage, withIntermediateDirectories: true)
        let stub = FakeStore(fixture: URL(fileURLWithPath: CommandLine.arguments[1]))
        let store = OriginalIPAStore(root: root.appendingPathComponent("saved"))
        let client = AppStoreBackupClient(transport: AppStoreBackupTransport(send: { await stub.send($0) },
            cancel: { id in Task { await stub.cancel(id) } }), store: store, temporaryRoot: stage)
        let target = OriginalIPATarget(name: "Sample", bundleID: "org.example.backup", version: "2.0",
                                        appStoreID: 42, externalVersionID: 1001)
        let account = try await client.account()
        precondition(account == nil)
        do {
            _ = try await client.login(email: "owner@example.invalid", password: "fixture-only")
            preconditionFailure("2FA challenge was ignored")
        } catch let error as AppStoreBackupError { precondition(error.code == "auth_code_required") }
        let record = try await client.backup(target)
        precondition(record.appStoreID == 42 && record.externalVersionID == 1001)
        let requests = await stub.received
        let request = requests.last!
        precondition(request["appStoreID"] as? Int == 42 && request["versionID"] as? Int == 1001)
        precondition(request["action"] as? String == "download" && request["password"] == nil)
        do { let contents = try files.contentsOfDirectory(atPath: stage.path); precondition(contents.isEmpty) }
        await stub.configure(.wrongPath)
        do {
            _ = try await client.backup(target)
            preconditionFailure("unowned output path accepted")
        } catch let error as AppStoreBackupError { precondition(error.code == "invalid_response") }
        await stub.configure(.denied)
        do {
            _ = try await client.backup(target)
            preconditionFailure("license failure accepted")
        } catch let error as AppStoreBackupError { precondition(error.code == "app_not_owned") }
        do { let contents = try files.contentsOfDirectory(atPath: stage.path); precondition(contents.isEmpty) }
        await stub.configure(.waitForCancel)
        let task = Task { try await client.backup(target) }
        await stub.waitUntilEntered()
        do {
            _ = try await client.account()
            preconditionFailure("concurrent operation accepted")
        } catch let error as AppStoreBackupError { precondition(error.code == "busy") }
        task.cancel()
        do {
            _ = try await task.value
            preconditionFailure("cancelled download saved")
        } catch is CancellationError {}
        let cancelled = await stub.cancelled
        let latest = await stub.received.last!
        precondition(cancelled == [latest["operationID"] as! String])
        do { let contents = try files.contentsOfDirectory(atPath: stage.path); precondition(contents.isEmpty) }
        let remaining = try await store.list()
        precondition(remaining == [record])
        let finalAccount = try await client.account()
        precondition(finalAccount == nil)
        print("Store backup client tests passed: IDs, license errors, 2FA, output ownership, cancellation, cleanup")
    }
}
