import SwiftUI
import UniformTypeIdentifiers

struct ContentView: View {
    @StateObject private var vm = SignerViewModel()
    @State private var isWindowDropTargeted = false

    private static let dateFormatter: DateFormatter = {
        let df = DateFormatter()
        df.dateFormat = "yyyy-MM-dd"
        return df
    }()

    var body: some View {
        VStack(spacing: 14) {
            headerBar

            ScrollView {
                VStack(spacing: 12) {
                    ipaCard
                    profileCard
                    certificateSection
                    optionsSection
                    outputSection
                    actionBar
                }
                .padding(.horizontal, 18)
                .padding(.vertical, 4)
            }

            LogConsoleView(logs: vm.logs, onClear: vm.clearLogs)
                .frame(minHeight: 150, maxHeight: 210)
                .padding(.horizontal, 18)
                .padding(.bottom, 16)
        }
        .frame(minWidth: 640, minHeight: 680)
        .overlay {
            if isWindowDropTargeted {
                RoundedRectangle(cornerRadius: 14, style: .continuous)
                    .strokeBorder(Color.accentColor, style: StrokeStyle(lineWidth: 3, dash: [8]))
                    .background(Color.accentColor.opacity(0.06))
                    .padding(8)
                    .allowsHitTesting(false)
            }
        }
        .onDrop(of: [.fileURL], isTargeted: $isWindowDropTargeted) { providers in
            for provider in providers {
                _ = provider.loadObject(ofClass: URL.self) { url, _ in
                    guard let url else { return }
                    DispatchQueue.main.async {
                        vm.handleDroppedURLs([url])
                    }
                }
            }
            return true
        }
        .alert("输出文件已存在", isPresented: $vm.showOverwriteAlert) {
            Button("取消", role: .cancel) {
                vm.cancelOverwrite()
            }
            Button("覆盖", role: .destructive) {
                Task { await vm.confirmOverwriteAndSign() }
            }
        } message: {
            Text("目标路径已存在同名文件：\n\(vm.pendingOverwriteURL?.path ?? "")\n\n是否覆盖该文件？")
        }
    }

    private var headerBar: some View {
        HStack {
            VStack(alignment: .leading, spacing: 2) {
                Text("IPASigner")
                    .font(.title2.weight(.bold))
                Text("自动展开通配符权限 · 递归重签扩展与主程序")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            Spacer()
            Button {
                Task {
                    await vm.refreshIdentities()
                    await vm.refreshDevices()
                }
            } label: {
                Label("刷新证书与设备", systemImage: "arrow.clockwise")
            }
            .controlSize(.small)
        }
        .padding(.horizontal, 18)
        .padding(.top, 14)
    }

    private var ipaCard: some View {
        DropZoneCard(
            title: vm.ipaInfo.map { "\($0.appName) (v\($0.version))" } ?? "原版 IPA 文件",
            subtitle: ipaSubtitle,
            iconName: "shippingbox.fill",
            accentColor: .blue,
            badgeText: vm.isLoadingIPA ? "解析中..." : (vm.ipaInfo.map { "\($0.plugins.count) 个扩展" }),
            badgeColor: .blue,
            actionTitle: "选择 IPA",
            onTap: vm.pickIPA,
            onDropURL: { vm.handleDroppedURLs([$0]) }
        )
    }

    private var ipaSubtitle: String {
        guard let info = vm.ipaInfo else {
            return "拖入或选择需要重签的 .ipa 文件"
        }
        var parts = ["Bundle ID: \(info.bundleID)"]
        if !info.plugins.isEmpty {
            parts.append("PlugIns: \(info.plugins.map(\.name).joined(separator: ", "))")
        }
        return parts.joined(separator: "  ·  ")
    }

    private var profileCard: some View {
        DropZoneCard(
            title: vm.profileInfo?.name ?? "描述文件 (.mobileprovision)",
            subtitle: profileSubtitle,
            iconName: "doc.badge.gearshape.fill",
            accentColor: .purple,
            badgeText: profileBadgeText,
            badgeColor: profileBadgeColor,
            actionTitle: "选择描述文件",
            onTap: vm.pickProfile,
            onDropURL: { vm.handleDroppedURLs([$0]) }
        )
    }

    private var profileSubtitle: String {
        guard let info = vm.profileInfo else {
            return "拖入或选择 .mobileprovision 描述文件（支持通配符 .*）"
        }
        let exp = info.expirationDate.map { Self.dateFormatter.string(from: $0) } ?? "-"
        return "App ID: \(info.applicationIdentifier)  ·  Team: \(info.teamName)  ·  到期: \(exp)"
    }

    private var profileBadgeText: String? {
        guard let info = vm.profileInfo else { return nil }
        if info.isExpired { return "已过期" }
        return info.isWildcard ? "通配符" : "固定 ID"
    }

    private var profileBadgeColor: Color {
        guard let info = vm.profileInfo else { return .purple }
        if info.isExpired { return .red }
        return info.isWildcard ? .green : .orange
    }

    private var certificateSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Label("签名证书", systemImage: "checkmark.seal.fill")
                    .font(.headline)
                Spacer()
                Picker("", selection: $vm.certMode) {
                    ForEach(CertificateSourceMode.allCases) { mode in
                        Text(mode.rawValue).tag(mode)
                    }
                }
                .pickerStyle(.segmented)
                .frame(width: 200)
            }

            if vm.certMode == .keychain {
                VStack(alignment: .leading, spacing: 6) {
                    HStack(spacing: 10) {
                        Picker("证书", selection: $vm.selectedIdentitySHA1) {
                            if vm.keychainIdentities.isEmpty {
                                Text("未找到有效签名证书").tag("")
                            }
                            ForEach(vm.keychainIdentities) { cert in
                                Text(cert.displayLabel).tag(cert.sha1)
                            }
                        }
                        .labelsHidden()

                        if let matched = vm.certificateMatchesProfile {
                            Label(
                                matched ? "与描述文件匹配" : "与描述文件不匹配",
                                systemImage: matched ? "checkmark.circle.fill" : "exclamationmark.triangle.fill"
                            )
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(matched ? .green : .red)
                            .fixedSize()
                        }
                    }

                    if let cert = vm.selectedIdentity {
                        HStack(spacing: 8) {
                            Text(cert.isPersonal ? "类型: 个人" : "类型: 团队 (\(cert.organization))")
                            if !cert.teamID.isEmpty {
                                Text("·")
                                Text("Team ID: \(cert.teamID)")
                            }
                            if let exp = cert.expirationDate {
                                Text("·")
                                Text("到期: \(Self.dateFormatter.string(from: exp))")
                            }
                        }
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    }
                }
            } else {
                VStack(spacing: 8) {
                    HStack {
                        Text(vm.p12URL?.lastPathComponent ?? "未选择 .p12 文件（可直接拖入窗口）")
                            .font(.subheadline)
                            .foregroundStyle(vm.p12URL == nil ? .secondary : .primary)
                            .lineLimit(1)
                        Spacer()
                        Button("选择 P12", action: vm.pickP12)
                    }

                    SecureField("P12 密码（无密码留空）", text: $vm.p12Password)
                        .textFieldStyle(.roundedBorder)
                }
            }
        }
        .padding(12)
        .background(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .fill(Color(nsColor: .controlBackgroundColor))
        )
        .overlay(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .strokeBorder(Color.secondary.opacity(0.22))
        )
    }

    private var optionsSection: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text("自定义 Bundle ID（可选）")
                    .font(.subheadline.weight(.semibold))
                Spacer()
                if let expected = vm.profileInfo?.explicitBundleID, vm.effectiveBundleID != expected {
                    Button("一键填入 \(expected)") {
                        vm.applyProfileExplicitBundleID()
                    }
                    .controlSize(.small)
                }
            }

            TextField(
                vm.ipaInfo.map { "留空则保持原样 (\($0.bundleID))" } ?? "留空则保持原 App Bundle ID",
                text: $vm.customBundleID
            )
            .textFieldStyle(.roundedBorder)

            if let warning = vm.bundleIDMismatchWarning {
                Label(warning, systemImage: "exclamationmark.triangle.fill")
                    .font(.caption)
                    .foregroundStyle(.orange)
            }
        }
        .padding(12)
        .background(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .fill(Color(nsColor: .controlBackgroundColor))
        )
        .overlay(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .strokeBorder(Color.secondary.opacity(0.22))
        )
    }

    private var outputSection: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Label("输出文件设置", systemImage: "folder.badge.gearshape")
                    .font(.subheadline.weight(.semibold))
                Spacer()
                if vm.customOutputDirectory != nil {
                    Button("恢复默认目录") {
                        vm.resetOutputDirectory()
                    }
                    .buttonStyle(.borderless)
                    .controlSize(.small)
                }
                Button("选择目录") {
                    vm.pickOutputDirectory()
                }
                .controlSize(.small)
            }

            Text(vm.outputDirectoryDisplay)
                .font(.caption)
                .foregroundStyle(.secondary)
                .lineLimit(1)
                .truncationMode(.middle)

            HStack(spacing: 8) {
                TextField(vm.outputFileNamePlaceholder, text: $vm.customOutputFileName)
                    .textFieldStyle(.roundedBorder)

                Button("填入时间戳") {
                    vm.fillTimestampFileName()
                }
                .controlSize(.small)
                .disabled(vm.ipaInfo == nil)
            }
        }
        .padding(12)
        .background(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .fill(Color(nsColor: .controlBackgroundColor))
        )
        .overlay(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .strokeBorder(Color.secondary.opacity(0.22))
        )
    }

    private var actionBar: some View {
        VStack(spacing: 10) {
            HStack(spacing: 10) {
                Button {
                    Task { await vm.startSigning() }
                } label: {
                    HStack(spacing: 6) {
                        if vm.isSigning {
                            ProgressView()
                                .controlSize(.small)
                        } else {
                            Image(systemName: "signature")
                        }
                        Text(vm.isSigning ? "正在重签..." : "开始重签")
                            .fontWeight(.semibold)
                    }
                    .frame(maxWidth: .infinity)
                }
                .buttonStyle(.borderedProminent)
                .controlSize(.large)
                .disabled(!vm.canSign)

                if vm.lastSignedIPAURL != nil {
                    Button {
                        vm.revealSignedIPA()
                    } label: {
                        Label("在访达中显示", systemImage: "folder")
                    }
                    .controlSize(.large)
                }
            }

            if vm.lastSignedIPAURL != nil {
                HStack(spacing: 10) {
                    Image(systemName: "iphone")
                        .foregroundStyle(.secondary)
                    if vm.devices.isEmpty {
                        Text("未检测到已连接的 iOS 设备（用数据线连接后点右上角刷新）")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                        Spacer()
                    } else {
                        Picker("设备", selection: $vm.selectedDeviceID) {
                            ForEach(vm.devices) { device in
                                Text(device.displayTitle).tag(device.id)
                            }
                        }
                        .labelsHidden()

                        Button {
                            Task { await vm.installSignedIPA() }
                        } label: {
                            if vm.isInstalling {
                                ProgressView().controlSize(.small)
                            } else {
                                Label("直接安装到设备", systemImage: "arrow.down.app")
                            }
                        }
                        .disabled(vm.isInstalling || vm.selectedDeviceID.isEmpty)
                    }
                }
                .padding(10)
                .background(
                    RoundedRectangle(cornerRadius: 10, style: .continuous)
                        .fill(Color.green.opacity(0.08))
                )
            }
        }
    }
}
