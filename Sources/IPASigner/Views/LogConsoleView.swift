import AppKit
import SwiftUI

struct LogConsoleView: View {
    let logs: [LogEntry]
    let onClear: () -> Void

    @State private var copiedFeedback = false

    private static let timeFormatter: DateFormatter = {
        let df = DateFormatter()
        df.dateFormat = "HH:mm:ss"
        return df
    }()

    private let panelBackground = Color(red: 0.11, green: 0.115, blue: 0.135)
    private let headerBackground = Color(red: 0.145, green: 0.15, blue: 0.175)

    var body: some View {
        VStack(spacing: 0) {
            headerBar

            Rectangle()
                .fill(Color.white.opacity(0.08))
                .frame(height: 1)

            ScrollViewReader { proxy in
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 5) {
                        if logs.isEmpty {
                            HStack(spacing: 6) {
                                Text("$")
                                    .foregroundStyle(Color(red: 0.32, green: 0.86, blue: 0.56))
                                Text("等待拖入 .ipa、.mobileprovision 或 .p12 ...")
                                    .foregroundStyle(Color.white.opacity(0.38))
                            }
                            .font(.system(size: 11.5, design: .monospaced))
                            .padding(.vertical, 4)
                        } else {
                            ForEach(logs) { entry in
                                HStack(alignment: .top, spacing: 8) {
                                    Text(Self.timeFormatter.string(from: entry.timestamp))
                                        .foregroundStyle(Color.white.opacity(0.32))
                                        .fixedSize()
                                    Text(entry.message)
                                        .foregroundStyle(color(for: entry.level))
                                        .lineSpacing(2)
                                        .textSelection(.enabled)
                                }
                                .font(.system(size: 11.5, design: .monospaced))
                                .id(entry.id)
                            }
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(12)
                }
                .onChange(of: logs.count) { _ in
                    if let last = logs.last {
                        withAnimation(.easeOut(duration: 0.15)) {
                            proxy.scrollTo(last.id, anchor: .bottom)
                        }
                    }
                }
            }
        }
        .background(panelBackground)
        .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .strokeBorder(Color.white.opacity(0.09), lineWidth: 1)
        )
        .shadow(color: Color.black.opacity(0.10), radius: 6, y: 2)
    }

    private var headerBar: some View {
        HStack(spacing: 8) {
            Image(systemName: "terminal.fill")
                .font(.system(size: 11))
                .foregroundStyle(Color.white.opacity(0.55))

            Text("运行日志")
                .font(.system(size: 12, weight: .semibold))
                .foregroundStyle(Color.white.opacity(0.85))

            if !logs.isEmpty {
                Text("\(logs.count)")
                    .font(.system(size: 10, weight: .medium, design: .monospaced))
                    .foregroundStyle(Color.white.opacity(0.55))
                    .padding(.horizontal, 5)
                    .padding(.vertical, 1)
                    .background(Color.white.opacity(0.09), in: Capsule())
            }

            Spacer()

            Button {
                let text = logs.map { "[\(Self.timeFormatter.string(from: $0.timestamp))] \($0.message)" }.joined(separator: "\n")
                NSPasteboard.general.clearContents()
                NSPasteboard.general.setString(text, forType: .string)
                copiedFeedback = true
                DispatchQueue.main.asyncAfter(deadline: .now() + 1.2) {
                    copiedFeedback = false
                }
            } label: {
                Label(copiedFeedback ? "已复制" : "复制", systemImage: copiedFeedback ? "checkmark" : "doc.on.doc")
                    .font(.system(size: 11))
                    .foregroundStyle(copiedFeedback ? Color(red: 0.32, green: 0.86, blue: 0.56) : Color.white.opacity(logs.isEmpty ? 0.25 : 0.65))
            }
            .buttonStyle(.plain)
            .disabled(logs.isEmpty)

            Button(action: onClear) {
                Label("清空", systemImage: "trash")
                    .font(.system(size: 11))
                    .foregroundStyle(Color.white.opacity(logs.isEmpty ? 0.25 : 0.65))
            }
            .buttonStyle(.plain)
            .disabled(logs.isEmpty)
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 9)
        .background(headerBackground)
    }

    private func color(for level: LogLevel) -> Color {
        switch level {
        case .info: return Color.white.opacity(0.88)
        case .success: return Color(red: 0.32, green: 0.86, blue: 0.56)
        case .warning: return Color(red: 0.98, green: 0.74, blue: 0.30)
        case .error: return Color(red: 0.98, green: 0.42, blue: 0.42)
        }
    }
}
