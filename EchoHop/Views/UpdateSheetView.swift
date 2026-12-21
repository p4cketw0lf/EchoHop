import SwiftUI

struct UpdateSheetView: View {
    @Environment(\.openURL) private var openURL
    @Bindable var updater: UpdateChecker

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            header

            Divider()

            content

            Divider()

            footer
        }
        .padding(20)
        .frame(width: 460)
    }

    private var header: some View {
        HStack(spacing: 12) {
            Image(systemName: "arrow.down.circle.fill")
                .font(.system(size: 28))
                .foregroundStyle(TelemetryTheme.brandGradient)

            VStack(alignment: .leading, spacing: 2) {
                Text("EchoHop Updates")
                    .font(.title3.bold())
                Text("Installed version \(updater.currentVersion) (build \(updater.currentBuild))")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }

            Spacer()
        }
    }

    @ViewBuilder
    private var content: some View {
        switch updater.state {
        case .idle, .checking:
            HStack(spacing: 12) {
                ProgressView()
                    .controlSize(.small)
                Text("Checking GitHub for the latest release...")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.vertical, 12)

        case .upToDate(let currentVersion):
            HStack(spacing: 12) {
                Image(systemName: "checkmark.seal.fill")
                    .font(.title2)
                    .foregroundStyle(TelemetryTheme.emerald)
                VStack(alignment: .leading, spacing: 2) {
                    Text("You're up to date!")
                        .font(.headline)
                    Text("EchoHop \(currentVersion) is currently the newest version available.")
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                }
            }
            .padding(.vertical, 8)

        case .updateAvailable(let release):
            VStack(alignment: .leading, spacing: 12) {
                HStack(spacing: 8) {
                    Text("Version \(release.version) is available")
                        .font(.headline)
                    Spacer()
                    if let size = release.dmgSize {
                        Text(ByteCountFormatter.string(fromByteCount: size, countStyle: .file))
                            .font(.caption.monospacedDigit())
                            .foregroundStyle(.secondary)
                    }
                }

                if !release.releaseNotes.isEmpty {
                    ScrollView {
                        Text(release.releaseNotes)
                            .font(.callout)
                            .foregroundStyle(.secondary)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .textSelection(.enabled)
                    }
                    .frame(maxHeight: 160)
                    .padding(10)
                    .background(
                        RoundedRectangle(cornerRadius: 8, style: .continuous)
                            .fill(Color.secondary.opacity(0.08))
                    )
                }

                HStack(alignment: .top, spacing: 8) {
                    Image(systemName: "info.circle")
                        .foregroundStyle(TelemetryTheme.cyan)
                        .padding(.top, 1)
                    Text("Clicking Download & Update will download the .dmg to your Downloads folder, open it, and quit EchoHop so you can drag the new version into Applications.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }

        case .downloading(let release, let progress, let received, let total):
            VStack(alignment: .leading, spacing: 10) {
                Text("Downloading EchoHop \(release.version)...")
                    .font(.headline)

                if let progress {
                    ProgressView(value: progress)
                } else {
                    ProgressView()
                }

                HStack {
                    Text(ByteCountFormatter.string(fromByteCount: received, countStyle: .file))
                        .font(.caption.monospacedDigit())
                        .foregroundStyle(.secondary)
                    if let total {
                        Text("of \(ByteCountFormatter.string(fromByteCount: total, countStyle: .file))")
                            .font(.caption.monospacedDigit())
                            .foregroundStyle(.secondary)
                    }
                    Spacer()
                    if let progress {
                        Text("\(Int(progress * 100))%")
                            .font(.caption.monospacedDigit().weight(.semibold))
                    }
                }
            }
            .padding(.vertical, 6)

        case .openingInstaller(let release):
            HStack(spacing: 12) {
                ProgressView()
                    .controlSize(.small)
                VStack(alignment: .leading, spacing: 2) {
                    Text("Opening EchoHop \(release.version) installer...")
                        .font(.headline)
                    Text("EchoHop will close automatically so you can drag the update to Applications.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }
            .padding(.vertical, 8)

        case .error(let message):
            HStack(alignment: .top, spacing: 10) {
                Image(systemName: "exclamationmark.triangle.fill")
                    .font(.title3)
                    .foregroundStyle(TelemetryTheme.amber)
                Text(message)
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .padding(.vertical, 6)
        }
    }

    @ViewBuilder
    private var footer: some View {
        HStack {
            switch updater.state {
            case .idle, .checking:
                Spacer()
                Button("Close") {
                    updater.cancelActiveOperation()
                    updater.isSheetPresented = false
                }
                .keyboardShortcut(.cancelAction)

            case .upToDate:
                Button("View Releases") {
                    openURL(UpdateChecker.releasesPageURL)
                }
                Spacer()
                Button("Done") {
                    updater.isSheetPresented = false
                }
                .keyboardShortcut(.defaultAction)

            case .updateAvailable(let release):
                Button("Release Notes") {
                    openURL(release.releasePageURL)
                }
                Spacer()
                Button("Later") {
                    updater.isSheetPresented = false
                }
                .keyboardShortcut(.cancelAction)
                Button(release.dmgURL != nil ? "Download & Update" : "Open on GitHub") {
                    updater.downloadAndInstallUpdate(release)
                }
                .buttonStyle(.borderedProminent)
                .keyboardShortcut(.defaultAction)

            case .downloading:
                Spacer()
                Button("Cancel Download") {
                    updater.cancelActiveOperation()
                }
                .keyboardShortcut(.cancelAction)

            case .openingInstaller:
                Spacer()

            case .error:
                Button("Open Releases Page") {
                    openURL(UpdateChecker.releasesPageURL)
                }
                Spacer()
                Button("Close") {
                    updater.isSheetPresented = false
                }
                .keyboardShortcut(.cancelAction)
                Button("Try Again") {
                    updater.checkForUpdates()
                }
                .buttonStyle(.borderedProminent)
            }
        }
    }
}
