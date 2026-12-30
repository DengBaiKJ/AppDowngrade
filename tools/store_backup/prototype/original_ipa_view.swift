import SwiftUI
import UIKit

struct OriginalIPABackupsView: View {
    let target: OriginalIPATarget
    @State private var records: [OriginalIPARecord] = []
    @State private var loading = true
    @State private var loadFailed = false
    @State private var started = false
    @State private var accountChecked = false
    @State private var account: String?
    @State private var email = ""
    @State private var password = ""
    @State private var code = ""
    @State private var needsCode = false
    @State private var transfer: Task<Void, Never>?
    @State private var status = ""
    @State private var confirmation: String?
    @State private var problem: IPAProblem?
    @FocusState private var focused: LoginField?

    private enum LoginField: Hashable { case email, password, code }

    private var validTarget: Bool {
        (target.appStoreID ?? 0) > 0 && (target.externalVersionID ?? 0) > 0
    }

    private var validLogin: Bool {
        !email.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            && email.utf8.count <= 1024 && !password.isEmpty && password.utf8.count <= 4096
            && (!needsCode || code.count == 6)
    }

    var body: some View {
        List {
            Section {
                if let account {
                    HStack {
                        Label(account, systemImage: "person.crop.circle")
                            .lineLimit(1)
                            .truncationMode(.middle)
                            .privacySensitive()
                        Spacer()
                        Button("切换账号", action: switchAccount)
                            .buttonStyle(.borderless)
                            .disabled(transfer != nil)
                    }
                } else if accountChecked && validTarget {
                    loginFields
                        .disabled(transfer != nil)
                }

                if let transfer {
                    IPAProgressRow(action: status) { transfer.cancel() }
                        .id(status)
                } else if !validTarget {
                    Text("未找到所选版本的下载信息")
                        .foregroundStyle(.secondary)
                } else if !accountChecked {
                    Button("重新读取账号", systemImage: "arrow.clockwise", action: prepare)
                } else if account != nil {
                    Button(records.isEmpty ? "备份 IPA" : "重新备份", systemImage: "arrow.down.circle", action: startBackup)
                } else {
                    Button(needsCode ? "验证并备份" : "登录并备份", action: signIn)
                        .disabled(!validLogin)
                }

                if let confirmation, transfer == nil {
                    Label(confirmation, systemImage: "checkmark.circle")
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                }
            } header: {
                Text("\(target.name) \(target.version)")
                    .textCase(nil)
                    .font(.headline)
                    .foregroundStyle(.primary)
            }

            Section("已有文件") {
                if loading {
                    ProgressView("正在读取备份")
                } else if loadFailed {
                    Button("重新读取备份", systemImage: "arrow.clockwise") {
                        start("读取备份") { try await reload() }
                    }
                } else if records.isEmpty {
                    Text("暂无备份").foregroundStyle(.secondary)
                } else {
                    ForEach(records) { record in
                        NavigationLink {
                            IPARecordDetails(record: record)
                        } label: {
                            VStack(alignment: .leading, spacing: 4) {
                                Text(record.fileName)
                                    .lineLimit(2)
                                    .truncationMode(.middle)
                                Text("\(record.savedAt, format: .dateTime.year().month().day().hour().minute()) · \(record.byteCount, format: .byteCount(style: .file))")
                                    .font(.subheadline)
                                    .foregroundStyle(.secondary)
                            }
                            .accessibilityElement(children: .combine)
                        }
                    }
                }
            }
            .disabled(transfer != nil)
        }
        .navigationTitle("原包备份")
        .navigationBarTitleDisplayMode(.inline)
        .listStyle(.insetGrouped)
        .task {
            guard !started else { return }
            started = true
            prepare()
        }
        .onDisappear {
            transfer?.cancel()
            password = ""
            code = ""
        }
        .alert(item: $problem) { $0.alert }
    }

    private var loginFields: some View {
        Group {
            TextField("Apple 账号", text: $email)
                .keyboardType(.emailAddress)
                .textContentType(.username)
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
                .privacySensitive()
                .focused($focused, equals: .email)
                .submitLabel(.next)
                .onSubmit { focused = .password }
                .onChange(of: email) {
                    needsCode = false
                    code = ""
                }
            SecureField("密码", text: $password)
                .textContentType(.password)
                .privacySensitive()
                .focused($focused, equals: .password)
                .submitLabel(.go)
                .onSubmit { if validLogin { signIn() } }
            if needsCode {
                TextField("六位验证码", text: $code)
                    .keyboardType(.numberPad)
                    .textContentType(.oneTimeCode)
                    .privacySensitive()
                    .focused($focused, equals: .code)
                    .onChange(of: code) {
                        code = String(code.filter { $0.isASCII && $0.isNumber }.prefix(6))
                    }
            }
        }
    }

    @MainActor
    private func prepare() {
        start("准备备份") {
            try await reload()
            guard validTarget else { return }
            account = try await AppStoreBackupClient.shared.account()
            try Task.checkCancellation()
            accountChecked = true
            if account != nil && records.isEmpty {
                try await download()
            } else if !records.isEmpty {
                confirmation = "已有备份"
            }
        }
    }

    @MainActor
    private func signIn() {
        guard validLogin, validTarget else { return }
        focused = nil
        let address = email.trimmingCharacters(in: .whitespacesAndNewlines)
        let secret = password
        let verification = needsCode ? code : ""
        start(needsCode ? "验证账号" : "登录") {
            account = try await AppStoreBackupClient.shared.login(email: address, password: secret, code: verification)
            password = ""
            code = ""
            needsCode = false
            try Task.checkCancellation()
            try await download()
        }
    }

    @MainActor
    private func switchAccount() {
        start("退出账号") {
            try await AppStoreBackupClient.shared.logout()
            account = nil
            accountChecked = true
            email = ""
            password = ""
            code = ""
            needsCode = false
        }
    }

    @MainActor
    private func startBackup() {
        guard validTarget, account != nil else { return }
        start("下载并保存") { try await download() }
    }

    @MainActor
    private func download() async throws {
        status = "下载并保存"
        let record = try await AppStoreBackupClient.shared.backup(target)
        try Task.checkCancellation()
        let message = records.contains { $0.id == record.id } ? "已有相同备份" : "已备份"
        records.removeAll { $0.id == record.id }
        records.append(record)
        records.sort { $0.savedAt > $1.savedAt }
        loadFailed = false
        confirmation = message
        AccessibilityNotification.Announcement(message).post()
    }

    @MainActor
    private func start(_ action: String, perform: @escaping @MainActor () async throws -> Void) {
        guard transfer == nil else { return }
        status = action
        confirmation = nil
        problem = nil
        transfer = Task {
            defer { transfer = nil }
            do {
                try Task.checkCancellation()
                try await perform()
            } catch {
                guard !Task.isCancelled, !(error is CancellationError) else {
                    password = ""
                    code = ""
                    return
                }
                let failure = error as? AppStoreBackupError
                if failure?.code == "auth_code_required" || failure?.code == "auth_rejected" {
                    needsCode = true
                    code = ""
                    focused = .code
                    if failure?.code == "auth_code_required" { return }
                }
                if failure?.code == "no_account" || failure?.code == "session_expired" {
                    account = nil
                    accountChecked = true
                    password = ""
                    code = ""
                    needsCode = false
                }
                problem = IPAProblem("无法\(status)", (error as? LocalizedError)?.errorDescription ?? "请稍后重试。")
            }
        }
    }

    @MainActor
    private func reload() async throws {
        loading = true
        defer { loading = false }
        do {
            records = try await OriginalIPAStore.shared.list().filter { target.matches($0) }
            loadFailed = false
        } catch {
            loadFailed = true
            throw error
        }
    }
}

private struct IPARecordDetails: View {
    let record: OriginalIPARecord
    @State private var checking = false
    @State private var share: IPAFileShare?
    @State private var problem: IPAProblem?

    var body: some View {
        List {
            Section {
                LabeledContent("版本", value: record.info.version)
                if !record.info.build.isEmpty {
                    LabeledContent("构建号", value: record.info.build)
                }
                if !record.info.minimumOS.isEmpty {
                    LabeledContent("最低系统", value: "iOS \(record.info.minimumOS)")
                }
                LabeledContent("Bundle ID", value: record.info.bundleID)
                    .textSelection(.enabled)
            } header: {
                Text(record.info.name).textCase(nil).font(.headline).foregroundStyle(.primary)
            }
            Section {
                LabeledContent("文件名", value: record.fileName)
                    .textSelection(.enabled)
                LabeledContent("文件大小", value: record.byteCount, format: .byteCount(style: .file))
                VStack(alignment: .leading, spacing: 6) {
                    Text("SHA-256")
                    Text(record.sha256)
                        .font(.system(.footnote, design: .monospaced))
                        .textSelection(.enabled)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            Section {
                if checking {
                    IPAProgressRow(action: "校验文件") { checking = false }
                } else {
                    Button("分享原包", systemImage: "square.and.arrow.up") { checking = true }
                        .accessibilityHint("校验文件后打开分享菜单")
                }
            } footer: {
                Text("安装需原有授权，登录状态不随包迁移。")
            }
        }
        .navigationTitle("备份详情")
        .navigationBarTitleDisplayMode(.inline)
        .listStyle(.insetGrouped)
        .task(id: checking) {
            guard checking else { return }
            do {
                let file = try await OriginalIPAStore.shared.verifiedFile(record)
                guard checking, !Task.isCancelled else { return }
                share = IPAFileShare(file: file)
            } catch {
                guard !Task.isCancelled else { return }
                problem = IPAProblem("无法分享", (error as? LocalizedError)?.errorDescription ?? "文件不可用，请重新备份。")
            }
            checking = false
        }
        .sheet(item: $share) { $0 }
        .alert(item: $problem) { $0.alert }
    }
}

private struct IPAFileShare: UIViewControllerRepresentable, Identifiable {
    let file: URL
    nonisolated var id: URL { file }

    func makeUIViewController(context: Context) -> UIActivityViewController {
        UIActivityViewController(activityItems: [file], applicationActivities: nil)
    }

    func updateUIViewController(_ uiViewController: UIActivityViewController, context: Context) {}
}

private struct IPAProgressRow: View {
    let action: String
    let cancel: () -> Void
    @State private var cancelling = false

    var body: some View {
        HStack {
            ProgressView().accessibilityHidden(true)
            Text(cancelling ? "正在取消" : "正在\(action)")
            Spacer()
            Button(role: .cancel) {
                cancelling = true
                cancel()
            } label: {
                Text("取消").frame(minWidth: 44, minHeight: 44)
            }
            .buttonStyle(.borderless)
            .disabled(cancelling)
            .accessibilityLabel("取消\(action)")
        }
    }
}

private struct IPAProblem: Identifiable {
    let id = UUID()
    let alert: Alert

    init(_ title: String, _ message: String) {
        alert = Alert(title: Text(title), message: Text(message), dismissButton: .default(Text("好")))
    }
}
