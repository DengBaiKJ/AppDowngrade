import Foundation

struct AppStoreBackupError: LocalizedError, Equatable, Sendable {
    let code: String

    var errorDescription: String? {
        switch code {
        case "no_account": return "请先登录 Apple 账号。"
        case "auth_code_required": return "请输入 Apple 账号的验证码。"
        case "auth_rejected": return "验证码未通过，请重新输入。"
        case "session_expired": return "账号授权已失效，请重新登录。"
        case "app_not_owned": return "此账号没有该应用的下载许可。"
        case "storage": return "无法保存文件或账号，请检查储存空间后重试。"
        case "busy": return "上一项操作尚未结束，请稍后重试。"
        case "invalid_request": return "应用或版本信息不完整，请重新选择。"
        case "login_failed": return "登录未完成，请检查账号、密码和网络后重试。"
        case "invalid_response": return "下载组件返回了无效结果，请重试。"
        default: return "无法下载所选版本，请检查账号授权和网络后重试。"
        }
    }
}

/// Transport is injectable so account and transfer state can be tested without
/// making Apple requests or storing real credentials.
struct AppStoreBackupTransport: Sendable {
    let send: @Sendable (String) async -> String
    let cancel: @Sendable (String) -> Void
}

actor AppStoreBackupClient {
    private struct Request: Encodable, Sendable {
        let operationID = UUID().uuidString
        let action: String
        var email: String?
        var password: String?
        var authCode: String?
        var appStoreID: Int64?
        var versionID: Int64?
        var bundleID: String?
        var name: String?
        var outputPath: String?
    }

    private struct Response: Decodable {
        let ok: Bool
        let code: String
        let maskedEmail: String?
        let path: String?
    }

    private let transport: AppStoreBackupTransport
    private let store: OriginalIPAStore
    private let temporaryRoot: URL
    private var activeOperation: String?

    init(transport: AppStoreBackupTransport, store: OriginalIPAStore = .shared,
         temporaryRoot: URL = FileManager.default.temporaryDirectory) {
        self.transport = transport
        self.store = store
        self.temporaryRoot = temporaryRoot
    }

    func account() async throws -> String? {
        let response = try await perform(Request(action: "status"))
        if response.code == "no_account" { return nil }
        return try accountLabel(response)
    }

    func login(email: String, password: String, code: String = "") async throws -> String {
        let email = email.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !email.isEmpty, email.utf8.count <= 320,
              !password.isEmpty, password.utf8.count <= 4096,
              code.isEmpty || (code.count == 6 && code.utf8.allSatisfy({ (48...57).contains($0) })) else {
            throw AppStoreBackupError(code: "invalid_request")
        }
        var request = Request(action: "login")
        request.email = email
        request.password = password
        request.authCode = code
        return try accountLabel(await perform(request))
    }

    func logout() async throws {
        _ = try await perform(Request(action: "logout"))
    }

    func backup(_ target: OriginalIPATarget) async throws -> OriginalIPARecord {
        guard let appID = target.appStoreID, appID > 0,
              let versionID = target.externalVersionID, versionID > 0,
              !target.bundleID.isEmpty else { throw AppStoreBackupError(code: "invalid_request") }
        try Task.checkCancellation()
        let directory = temporaryRoot.appendingPathComponent("AppStoreBackup-" + UUID().uuidString, isDirectory: true)
        let output = directory.appendingPathComponent("download.ipa")
        do {
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true,
                                                     attributes: [.posixPermissions: 0o700])
        } catch {
            throw AppStoreBackupError(code: "storage")
        }
        defer { try? FileManager.default.removeItem(at: directory) }
        var request = Request(action: "download")
        request.appStoreID = appID
        request.versionID = versionID
        request.bundleID = target.bundleID
        request.name = target.name
        request.outputPath = output.path
        let response = try await perform(request)
        guard response.path == output.path else { throw AppStoreBackupError(code: "invalid_response") }
        try Task.checkCancellation()
        return try await store.acceptStoreDownload(output, for: target)
    }

    private func accountLabel(_ response: Response) throws -> String {
        guard let label = response.maskedEmail, !label.isEmpty, label.utf8.count <= 512,
              label.rangeOfCharacter(from: .controlCharacters) == nil else {
            throw AppStoreBackupError(code: "invalid_response")
        }
        return label
    }

    private func perform(_ request: Request) async throws -> Response {
        try Task.checkCancellation()
        guard activeOperation == nil else { throw AppStoreBackupError(code: "busy") }
        activeOperation = request.operationID
        defer { activeOperation = nil }
        let payload = try JSONEncoder().encode(request)
        guard let json = String(data: payload, encoding: .utf8) else {
            throw AppStoreBackupError(code: "invalid_request")
        }
        let transport = transport
        let operationID = request.operationID
        let text = await withTaskCancellationHandler {
            await transport.send(json)
        } onCancel: {
            transport.cancel(operationID)
        }
        try Task.checkCancellation()
        guard let data = text.data(using: .utf8), data.count <= 16384,
              let response = try? JSONDecoder().decode(Response.self, from: data) else {
            throw AppStoreBackupError(code: "invalid_response")
        }
        if response.code == "cancelled" { throw CancellationError() }
        guard response.ok else { throw AppStoreBackupError(code: response.code) }
        return response
    }
}
