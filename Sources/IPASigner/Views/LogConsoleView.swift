import AppKit
import SwiftUI

struct LogConsoleView: View {
    let logs: [LogEntry]
    let onClear: () -> Void

    private static let timeFormatter: DateFormatter = {
        let df = DateFormatter()
        df.dateFormat = "HH:mm:ss"
        return df
    }()

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Label("运行日志", systemImage: "terminal")
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(.secondary)
                Spacer()
                Button("复制") {
                    let text = logs.map { "[\(Self.timeFormatter.string(from: $0.timestamp))] \($0.message)" }.joined(separator: "\n")
                    NSPasteboard.general.clearContents()
                    NSPasteboard.general.setString(text, forType: .string)
                }
                .buttonStyle(.borderless)
                .controlSize(.small)
                .disabled(logs.isEmpty)

                Button("清空", action: onClear)
                    .buttonStyle(.borderless)
                    .controlSize(.small)
                    .disabled(logs.isEmpty)
            }

            ScrollViewReader { proxy in
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 4) {
                        if logs.isEmpty {
                            Text("拖入 .ipa、.mobileprovision、.p12 即可开始重签。")
                                .font(.system(.caption, design: .monospaced))
                                .foregroundStyle(.tertiary)
                                .padding(.vertical, 6)
                        } else {
                            ForEach(logs) { entry in
                                HStack(alignment: .top, spacing: 6) {
                                    Text(Self.timeFormatter.string(from: entry.timestamp))
                                        .foregroundStyle(.tertiary)
                                    Text(entry.message)
                                        .foregroundStyle(color(for: entry.level))
                                        .textSelection(.enabled)
                                }
                                .font(.system(size: 11.5, design: .monospaced))
                                .id(entry.id)
                            }
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(10)
                }
                .background(
                    RoundedRectangle(cornerRadius: 10, style: .continuous)
                        .fill(Color(nsColor: .textBackgroundColor))
                )
                .overlay(
                    RoundedRectangle(cornerRadius: 10, style: .continuous)
                        .strokeBorder(Color.secondary.opacity(0.2))
                )
                .onChange(of: logs.count) { _ in
                    if let last = logs.last {
                        withAnimation(.easeOut(duration: 0.15)) {
                            proxy.scrollTo(last.id, anchor: .bottom)
                        }
                    }
                }
            }
        }
    }

    private func color(for level: LogLevel) -> Color {
        switch level {
        case .info: return .primary
        case .success: return .green
        case .warning: return .orange
        case .error: return .red
        }
    }
}
