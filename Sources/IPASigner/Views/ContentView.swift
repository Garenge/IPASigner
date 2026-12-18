import AppKit
import SwiftUI
import UniformTypeIdentifiers

struct ContentView: View {
    @StateObject private var vm = SignerViewModel()
    @AppStorage("IPASigner.showLogPanel") private var showLogPanel = false
    @State private var isWindowDropTargeted = false
    @State private var isLatestLogHovered = false
    @State private var clickMonitor: Any?

    private static let dateFormatter: DateFormatter = {
        let df = DateFormatter()
        df.dateFormat = "yyyy-MM-dd"
        return df
    }()

    private static let logTimeFormatter: DateFormatter = {
        let df = DateFormatter()
        df.dateFormat = "HH:mm:ss"
        return df
    }()

    var body: some View {
        Group {
            if showLogPanel {
                HSplitView {
                    leftPane
                        .frame(minWidth: 490, idealWidth: 550, maxWidth: .infinity, maxHeight: .infinity)

                    rightPane
                        .frame(minWidth: 300, idealWidth: 380, maxWidth: .infinity, maxHeight: .infinity)
                }
            } else {
                leftPane
                    .frame(minWidth: 490, maxWidth: .infinity, maxHeight: .infinity)
            }
        }
        .frame(minWidth: showLogPanel ? 820 : 490, minHeight: 580)
        .navigationTitle("IPASigner")
        .toolbar {
            ToolbarItemGroup(placement: .automatic) {
                Button {
                    Task {
                        await vm.refreshIdentities()
                        await vm.refreshDevices()
                    }
                } label: {
                    Label("刷新证书与设备", systemImage: "arrow.clockwise")
                }
                .help("刷新钥匙串证书与已连接的 iOS 设备")

                Button {
                    toggleLogPanel()
                } label: {
                    Label(showLogPanel ? "隐藏运行日志" : "显示运行日志", systemImage: "sidebar.right")
                        .foregroundStyle(showLogPanel ? Color.accentColor : Color.primary)
                }
                .help(showLogPanel ? "收起右侧运行日志面板" : "展开右侧运行日志面板")
            }
        }
        .onAppear {
            DispatchQueue.main.async {
                NSApp.keyWindow?.makeFirstResponder(nil)
            }
            installClickOutsideMonitor()
        }
        .onDisappear {
            if let monitor = clickMonitor {
                NSEvent.removeMonitor(monitor)
                clickMonitor = nil
            }
        }
        .overlay {
            if isWindowDropTargeted {
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .strokeBorder(Color.accentColor, style: StrokeStyle(lineWidth: 2.5, dash: [8]))
                    .background(Color.accentColor.opacity(0.05))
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

    // MARK: - Left & Right Panes

    private var leftPane: some View {
        VStack(spacing: 0) {
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    ipaFileGroup
                    signingConfigGroup
                    outputSettingsGroup
                }
                .padding(.horizontal, 16)
                .padding(.vertical, 14)
            }

            Divider()

            actionFooter
                .padding(.horizontal, 16)
                .padding(.vertical, 12)
                .background(Color(nsColor: .windowBackgroundColor))
        }
    }

    private var rightPane: some View {
        LogConsoleView(logs: vm.logs, onClear: vm.clearLogs)
            .padding(14)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    // MARK: - Group 1: IPA File

    private var ipaFileGroup: some View {
        VStack(alignment: .leading, spacing: 6) {
            sectionHeader("IPA 文件")

            DropZoneCard(
                title: vm.ipaInfo.map { "\($0.appName) (v\($0.version))" } ?? "原版 IPA 文件",
                subtitle: ipaSubtitle,
                iconName: "shippingbox.fill",
                isLoaded: vm.ipaInfo != nil,
                badgeText: vm.isLoadingIPA ? "解析中..." : (vm.ipaInfo.map { "\($0.plugins.count) 个扩展" }),
                badgeColor: .accentColor,
                actionTitle: vm.ipaInfo == nil ? "选择 IPA" : "更换",
                onTap: vm.pickIPA,
                onDropURL: { vm.handleDroppedURLs([$0]) }
            )
            .background(groupCardBackground)
            .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
            .overlay(groupCardBorder)
        }
    }

    // MARK: - Group 2: Signing Config (Profile + Certificate + Bundle ID)

    private var signingConfigGroup: some View {
        VStack(alignment: .leading, spacing: 6) {
            sectionHeader("签名配置")

            VStack(spacing: 0) {
                DropZoneCard(
                    title: vm.profileInfo?.name ?? "描述文件 (.mobileprovision)",
                    subtitle: profileSubtitle,
                    iconName: "doc.badge.gearshape.fill",
                    isLoaded: vm.profileInfo != nil,
                    badgeText: profileBadgeText,
                    badgeColor: profileBadgeColor,
                    actionTitle: vm.profileInfo == nil ? "选择文件" : "更换",
                    onTap: vm.pickProfile,
                    onDropURL: { vm.handleDroppedURLs([$0]) }
                )

                Divider()
                    .padding(.leading, 12)

                certificateRow
                    .padding(12)

                Divider()
                    .padding(.leading, 12)

                bundleIDRow
                    .padding(12)
            }
            .background(groupCardBackground)
            .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
            .overlay(groupCardBorder)
        }
    }

    // MARK: - Group 3: Output Settings

    private var outputSettingsGroup: some View {
        VStack(alignment: .leading, spacing: 6) {
            sectionHeader("输出设置")

            outputRow
                .padding(12)
                .background(groupCardBackground)
                .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                .overlay(groupCardBorder)
        }
    }

    private var certificateRow: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text("签名证书")
                    .font(.system(size: 12.5, weight: .semibold))
                Spacer()
                Picker("", selection: $vm.certMode) {
                    ForEach(CertificateSourceMode.allCases) { mode in
                        Text(mode.rawValue).tag(mode)
                    }
                }
                .pickerStyle(.segmented)
                .controlSize(.small)
                .frame(width: 176)
            }

            if vm.certMode == .keychain {
                VStack(alignment: .leading, spacing: 5) {
                    HStack(spacing: 8) {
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
                            HStack(spacing: 4) {
                                Image(systemName: matched ? "checkmark.circle.fill" : "exclamationmark.triangle.fill")
                                Text(matched ? "匹配" : "不匹配")
                            }
                            .font(.system(size: 11, weight: .medium))
                            .foregroundStyle(matched ? .green : .red)
                            .padding(.horizontal, 7)
                            .padding(.vertical, 2.5)
                            .background((matched ? Color.green : Color.red).opacity(0.10), in: Capsule())
                            .fixedSize()
                        }
                    }

                    if let cert = vm.selectedIdentity {
                        HStack(spacing: 6) {
                            Text(cert.isPersonal ? "个人证书" : cert.organization)
                            if !cert.teamID.isEmpty {
                                Text("·")
                                Text("Team: \(cert.teamID)")
                            }
                            if let exp = cert.expirationDate {
                                Text("·")
                                Text("到期: \(Self.dateFormatter.string(from: exp))")
                            }
                        }
                        .font(.system(size: 11))
                        .foregroundStyle(.secondary)
                    }
                }
            } else {
                VStack(spacing: 8) {
                    HStack {
                        Text(vm.p12URL?.lastPathComponent ?? "未选择 .p12 文件（可直接拖入窗口）")
                            .font(.system(size: 12))
                            .foregroundStyle(vm.p12URL == nil ? .secondary : .primary)
                            .lineLimit(1)
                        Spacer()
                        Button("选择 P12", action: vm.pickP12)
                            .controlSize(.small)
                    }

                    SecureField("P12 密码（无密码留空）", text: $vm.p12Password)
                        .textFieldStyle(.roundedBorder)
                }
            }
        }
    }

    private var bundleIDRow: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Text("自定义 Bundle ID")
                    .font(.system(size: 12.5, weight: .semibold))
                Text("可选")
                    .font(.system(size: 11))
                    .foregroundStyle(.tertiary)
                Spacer()
                if let expected = vm.profileInfo?.explicitBundleID, vm.effectiveBundleID != expected {
                    Button("填入 \(expected)") {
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
                    .font(.system(size: 11))
                    .foregroundStyle(.orange)
            }
        }
    }

    private var outputRow: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 8) {
                HStack(spacing: 5) {
                    Image(systemName: "folder")
                        .font(.system(size: 11))
                        .foregroundStyle(.secondary)
                    Text(vm.outputDirectoryDisplay)
                        .font(.system(size: 11.5))
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                        .truncationMode(.middle)
                }
                Spacer(minLength: 8)
                if vm.customOutputDirectory != nil {
                    Button("恢复默认") {
                        vm.resetOutputDirectory()
                    }
                    .buttonStyle(.borderless)
                    .controlSize(.small)
                    .foregroundStyle(.secondary)
                }
                Button("选择目录") {
                    vm.pickOutputDirectory()
                }
                .controlSize(.small)
            }

            HStack(spacing: 8) {
                TextField(vm.outputFileNamePlaceholder, text: $vm.customOutputFileName)
                    .textFieldStyle(.roundedBorder)

                Button("时间戳") {
                    vm.fillTimestampFileName()
                }
                .controlSize(.small)
                .disabled(vm.ipaInfo == nil)
                .help("在输出文件名后附加当前时间戳")
            }

            Toggle("签名完成后自动在访达中打开", isOn: $vm.autoRevealInFinder)
                .toggleStyle(.checkbox)
                .controlSize(.small)
                .font(.system(size: 11.5))
                .foregroundStyle(.secondary)
        }
    }

    // MARK: - Bottom Action Footer

    private var actionFooter: some View {
        VStack(spacing: 10) {
            if vm.lastSignedIPAURL != nil {
                HStack(spacing: 8) {
                    Circle()
                        .fill(.green)
                        .frame(width: 7, height: 7)

                    if vm.devices.isEmpty {
                        Text("重签完成 · 未检测到已连接的 iOS 设备")
                            .font(.system(size: 11.5))
                            .foregroundStyle(.secondary)
                        Spacer()
                    } else {
                        Picker("设备", selection: $vm.selectedDeviceID) {
                            ForEach(vm.devices) { device in
                                Text(device.displayTitle).tag(device.id)
                            }
                        }
                        .labelsHidden()
                        .controlSize(.small)

                        Button {
                            Task { await vm.installSignedIPA() }
                        } label: {
                            if vm.isInstalling {
                                ProgressView().controlSize(.mini)
                            } else {
                                Label("安装到设备", systemImage: "arrow.down.app")
                            }
                        }
                        .controlSize(.small)
                        .disabled(vm.isInstalling || vm.selectedDeviceID.isEmpty)
                    }
                }
                .padding(.horizontal, 10)
                .padding(.vertical, 7)
                .background(
                    RoundedRectangle(cornerRadius: 8, style: .continuous)
                        .fill(Color.primary.opacity(0.035))
                )
                .overlay(
                    RoundedRectangle(cornerRadius: 8, style: .continuous)
                        .strokeBorder(Color.primary.opacity(0.07))
                )
            }

            HStack(spacing: 10) {
                if !showLogPanel {
                    latestLogBar
                } else if vm.lastSignedIPAURL != nil {
                    Button {
                        vm.revealSignedIPA()
                    } label: {
                        Label("在访达中显示", systemImage: "folder")
                    }
                    .controlSize(.large)
                } else {
                    Text(readyHintText)
                        .font(.system(size: 11.5))
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }

                Spacer(minLength: 8)

                if !showLogPanel, vm.lastSignedIPAURL != nil {
                    Button {
                        vm.revealSignedIPA()
                    } label: {
                        Image(systemName: "folder")
                    }
                    .controlSize(.large)
                    .help("在访达中显示已签名的 IPA")
                }

                Button {
                    Task { await vm.startSigning() }
                } label: {
                    HStack(spacing: 6) {
                        if vm.isSigning {
                            ProgressView()
                                .controlSize(.small)
                        } else {
                            Image(systemName: "play.fill")
                                .font(.system(size: 11))
                        }
                        Text(vm.isSigning ? "正在重签..." : "开始重签")
                            .fontWeight(.medium)
                    }
                    .frame(minWidth: 106)
                }
                .buttonStyle(.borderedProminent)
                .controlSize(.large)
                .disabled(!vm.canSign)
            }
        }
    }

    private var latestLogBar: some View {
        Button {
            toggleLogPanel()
        } label: {
            HStack(spacing: 6) {
                if let latest = vm.logs.last {
                    Circle()
                        .fill(logIndicatorColor(for: latest.level))
                        .frame(width: 6, height: 6)
                    Text(Self.logTimeFormatter.string(from: latest.timestamp))
                        .font(.system(size: 11, design: .monospaced))
                        .foregroundStyle(.tertiary)
                        .fixedSize()
                    Text(latest.message)
                        .font(.system(size: 11.5))
                        .foregroundStyle(logTextColor(for: latest.level))
                        .lineLimit(1)
                        .truncationMode(.tail)
                } else {
                    Image(systemName: "terminal")
                        .font(.system(size: 11))
                        .foregroundStyle(.tertiary)
                    Text(readyHintText)
                        .font(.system(size: 11.5))
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                        .truncationMode(.tail)
                }
                Image(systemName: "chevron.right")
                    .font(.system(size: 9.5, weight: .semibold))
                    .foregroundStyle(.tertiary)
            }
            .padding(.horizontal, 8)
            .padding(.vertical, 6)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(
                RoundedRectangle(cornerRadius: 7, style: .continuous)
                    .fill(isLatestLogHovered ? Color.primary.opacity(0.06) : Color.primary.opacity(0.03))
            )
            .overlay(
                RoundedRectangle(cornerRadius: 7, style: .continuous)
                    .strokeBorder(Color.primary.opacity(isLatestLogHovered ? 0.12 : 0.06))
            )
        }
        .buttonStyle(.plain)
        .onHover { hovering in
            isLatestLogHovered = hovering
        }
        .help("点击展开完整运行日志")
    }

    private func toggleLogPanel() {
        let targetShow = !showLogPanel
        let logPanelWidth: CGFloat = 380

        guard let window = NSApp.keyWindow ?? NSApp.windows.first(where: { $0.isVisible }) else {
            showLogPanel = targetShow
            return
        }

        var frame = window.frame
        if targetShow {
            let expandedWidth = max(880, frame.width + logPanelWidth)
            frame.size.width = expandedWidth
            if let visibleFrame = window.screen?.visibleFrame, frame.maxX > visibleFrame.maxX {
                frame.origin.x = max(visibleFrame.minX, visibleFrame.maxX - frame.width)
            }
            showLogPanel = true
            DispatchQueue.main.async {
                window.setFrame(frame, display: true, animate: true)
            }
        } else {
            let collapsedWidth = max(540, frame.width - logPanelWidth)
            frame.size.width = collapsedWidth
            showLogPanel = false
            DispatchQueue.main.async {
                window.setFrame(frame, display: true, animate: true)
            }
        }
    }

    private func logIndicatorColor(for level: LogLevel) -> Color {
        switch level {
        case .info: return .accentColor
        case .success: return .green
        case .warning: return .orange
        case .error: return .red
        }
    }

    private func logTextColor(for level: LogLevel) -> Color {
        switch level {
        case .info: return .secondary
        case .success: return .primary
        case .warning: return .orange
        case .error: return .red
        }
    }

    // MARK: - Focus Management

    private func installClickOutsideMonitor() {
        guard clickMonitor == nil else { return }
        clickMonitor = NSEvent.addLocalMonitorForEvents(matching: .leftMouseDown) { event in
            guard let window = event.window,
                  window.firstResponder is NSTextView else {
                return event
            }
            if let contentView = window.contentView {
                let point = contentView.convert(event.locationInWindow, from: nil)
                if let hitView = contentView.hitTest(point), isEditableTextInput(hitView) {
                    return event
                }
            }
            window.makeFirstResponder(nil)
            return event
        }
    }

    private func isEditableTextInput(_ view: NSView) -> Bool {
        var current: NSView? = view
        while let v = current {
            if let textField = v as? NSTextField {
                return textField.isEditable
            }
            if let textView = v as? NSTextView {
                return textView.isEditable
            }
            current = v.superview
        }
        return false
    }

    // MARK: - Helpers

    private func sectionHeader(_ title: String) -> some View {
        Text(title)
            .font(.system(size: 11.5, weight: .semibold))
            .foregroundStyle(.secondary)
            .padding(.leading, 4)
    }

    private var groupCardBackground: some View {
        Color(nsColor: .controlBackgroundColor)
    }

    private var groupCardBorder: some View {
        RoundedRectangle(cornerRadius: 10, style: .continuous)
            .strokeBorder(Color.primary.opacity(0.09), lineWidth: 1)
    }

    private var readyHintText: String {
        if vm.ipaInfo == nil { return "拖入或选择 .ipa 文件以开始" }
        if vm.profileInfo == nil { return "请选择 .mobileprovision 描述文件" }
        if !vm.canSign { return "请检查签名证书配置" }
        return "配置就绪，点击右侧开始重签"
    }

    private var ipaSubtitle: String {
        guard let info = vm.ipaInfo else {
            return "拖入或选择需要重签的 .ipa 文件"
        }
        var parts = [info.bundleID]
        if !info.plugins.isEmpty {
            parts.append("PlugIns: \(info.plugins.map(\.name).joined(separator: ", "))")
        }
        return parts.joined(separator: "  ·  ")
    }

    private var profileSubtitle: String {
        guard let info = vm.profileInfo else {
            return "拖入或选择 .mobileprovision（支持通配符 .*）"
        }
        let exp = info.expirationDate.map { Self.dateFormatter.string(from: $0) } ?? "-"
        return "\(info.applicationIdentifier)  ·  \(info.teamName)  ·  到期 \(exp)"
    }

    private var profileBadgeText: String? {
        guard let info = vm.profileInfo else { return nil }
        if info.isExpired { return "已过期" }
        return info.isWildcard ? "通配符" : "固定 ID"
    }

    private var profileBadgeColor: Color {
        guard let info = vm.profileInfo else { return .secondary }
        if info.isExpired { return .red }
        return info.isWildcard ? .green : .orange
    }
}
