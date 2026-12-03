import SwiftUI

struct LogView: View {
    @ObservedObject var appLog = AppLog.shared
    @Environment(\.dismiss) private var dismiss
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.appLanguage) private var language
    @State private var copied = false

    private var shareText: String {
        var lines: [String] = []
        lines.append("EXTERNAL BLAZED X Log")
        lines.append("iOS \(AppInfo.osVersion) (\(AppInfo.osBuild)) — \(AppInfo.machineName)")
        lines.append("Generated: \(Date())")
        lines.append("")
        lines.append(contentsOf: appLog.entries)
        return lines.joined(separator: "\n")
    }

    var body: some View {
        NavigationStack {
            Group {
                if appLog.entries.isEmpty {
                    VStack(spacing: 14) {
                        AppRowIcon(systemName: "apple.terminal.fill", tint: AppTheme.accent)
                        Text(language.text("logs.empty_title"))
                            .font(.title3.bold())
                        Text(language.text("logs.empty_message"))
                            .font(.subheadline)
                            .foregroundStyle(.secondary)
                            .multilineTextAlignment(.center)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .padding(32)
                    .settingsOptionCardContent()
                } else {
                    ScrollViewReader { proxy in
                        ScrollView {
                            VStack(alignment: .leading, spacing: 10) {
                                HStack(spacing: 10) {
                                    AppRowIcon(systemName: "apple.terminal.fill", tint: AppTheme.accent)
                                    VStack(alignment: .leading, spacing: 2) {
                                        Text(language.text("logs.title"))
                                            .font(.subheadline.weight(.semibold))
                                        Text(language.text("logs.entry_count", Int64(appLog.entries.count)))
                                            .font(.caption)
                                            .foregroundStyle(.secondary)
                                    }
                                    Spacer(minLength: 0)
                                }
                                .settingsOptionCardContent()

                                LazyVStack(alignment: .leading, spacing: 8) {
                                    ForEach(Array(appLog.entries.enumerated()), id: \.offset) { index, entry in
                                        HStack(alignment: .top, spacing: 10) {
                                            AppRowIcon(systemName: "terminal.fill", tint: AppTheme.accent, symbolSize: 13, frameSize: 24)
                                            Text(entry)
                                                .font(.system(.caption, design: .monospaced))
                                                .foregroundStyle(.primary)
                                                .textSelection(.enabled)
                                                .frame(maxWidth: .infinity, alignment: .leading)
                                        }
                                        .settingsOptionCardContent()
                                        .id(index)
                                        .accessibilityLabel(language.text("accessibility.log_entry", Int64(index + 1), entry))
                                    }
                                }
                            }
                            .padding(AppTheme.pageInset)
                        }
                        .onChange(of: appLog.entries.count) { count in
                            guard count > 0 else { return }
                            if reduceMotion {
                                proxy.scrollTo(count - 1, anchor: .bottom)
                            } else {
                                withAnimation(.easeOut(duration: 0.2)) {
                                    proxy.scrollTo(count - 1, anchor: .bottom)
                                }
                            }
                        }
                    }
                }
            }
            .background {
                ZStack {
                    NeonBackdrop()
                    FallingRedParticlesBackdrop()
                }
            }
            .tint(AppTheme.accent)
            .navigationTitle(language.text("logs.title"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .navigationBarLeading) {
                    Button(language.text("logs.clear"), role: .destructive) { appLog.entries.removeAll() }
                        .buttonStyle(RedPulseButtonStyle(cornerRadius: 12))
                        .disabled(appLog.entries.isEmpty)
                }
                ToolbarItemGroup(placement: .navigationBarTrailing) {
                    Button {
                        UIPasteboard.general.string = shareText
                        copied = true
                        DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) { copied = false }
                    } label: {
                        Image(systemName: copied ? "checkmark" : "doc.on.doc")
                    }
                    .buttonStyle(RedPulseButtonStyle(cornerRadius: 12))
                    .disabled(appLog.entries.isEmpty)
                    .accessibilityLabel(language.text("logs.copy"))

                    ShareLink(item: shareText) {
                        Image(systemName: "square.and.arrow.up")
                    }
                    .buttonStyle(RedPulseButtonStyle(cornerRadius: 12))
                    .disabled(appLog.entries.isEmpty)
                    .accessibilityLabel(language.text("logs.share"))

                    Button(language.text("common.done")) { dismiss() }
                        .fontWeight(.semibold)
                        .buttonStyle(RedPulseButtonStyle(cornerRadius: 12))
                }
            }
        }
    }
}
