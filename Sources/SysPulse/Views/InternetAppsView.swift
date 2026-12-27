import SwiftUI
import AppKit

private enum AppTrafficFilter: String, CaseIterable, Identifiable {
    case all = "All"
    case active = "Active"
    case background = "Background"
    case gui = "GUI Apps"

    var id: String { rawValue }
}

private enum AppSortKey: String, CaseIterable, Identifiable {
    case speed = "Live Speed"
    case download = "Download"
    case upload = "Upload"
    case total = "Total Data"
    case sockets = "Sockets"
    case name = "Name"

    var id: String { rawValue }
}

struct InternetAppsView: View {
    @ObservedObject var store: TelemetryStore
    @State private var searchText = ""
    @State private var filter: AppTrafficFilter = .all
    @State private var sortKey: AppSortKey = .speed
    @State private var selectedAppID: String?
    @State private var confirmTerminateApp: NetworkAppEntry?

    private var filteredApps: [NetworkAppEntry] {
        var list = store.snapshot.networkApps
        switch filter {
        case .all: break
        case .active:
            list = list.filter { $0.totalSpeedBps > 32 || $0.connectionCount > 0 }
        case .background:
            list = list.filter { $0.isBackground }
        case .gui:
            list = list.filter { !$0.isBackground }
        }
        if !searchText.isEmpty {
            let q = searchText.lowercased()
            list = list.filter {
                $0.name.lowercased().contains(q)
                || ($0.bundleIdentifier?.lowercased().contains(q) ?? false)
                || $0.interfaceName.lowercased().contains(q)
                || String($0.pid).contains(q)
            }
        }
        switch sortKey {
        case .speed:
            return list.sorted { $0.totalSpeedBps > $1.totalSpeedBps }
        case .download:
            return list.sorted { $0.downloadBytesPerSec > $1.downloadBytesPerSec }
        case .upload:
            return list.sorted { $0.uploadBytesPerSec > $1.uploadBytesPerSec }
        case .total:
            return list.sorted { ($0.totalBytesIn + $0.totalBytesOut) > ($1.totalBytesIn + $1.totalBytesOut) }
        case .sockets:
            return list.sorted { $0.connectionCount > $1.connectionCount }
        case .name:
            return list.sorted { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
        }
    }

    private var selectedApp: NetworkAppEntry? {
        guard let id = selectedAppID else { return nil }
        return store.snapshot.networkApps.first { $0.id == id }
    }

    var body: some View {
        let apps = filteredApps
        let maxSpeed = max(apps.first?.totalSpeedBps ?? 1, 1024)
        let bgCount = store.snapshot.networkApps.filter { $0.isBackground }.count
        let activeCount = store.snapshot.networkApps.filter { $0.totalSpeedBps > 32 }.count

        HStack(spacing: 14) {
            VStack(spacing: 14) {
                // Header
                HStack(alignment: .bottom) {
                    VStack(alignment: .leading, spacing: 3) {
                        Text("Background & App Network")
                            .font(.system(size: 24, weight: .bold, design: .rounded))
                        Text("\(store.snapshot.networkApps.count) tracked • \(bgCount) background • \(activeCount) transferring now")
                            .font(.system(size: 12))
                            .foregroundStyle(.secondary)
                    }
                    Spacer()
                    StatusPill(
                        text: "Source: \(store.snapshot.networkAppsSource)",
                        color: store.snapshot.networkAppsSource == "nettop" ? SysPalette.healthy : SysPalette.warning,
                        pulsing: store.snapshot.networkAppsSource == "nettop"
                    )
                }

                if let msg = store.snapshot.networkAppsMessage {
                    HStack(spacing: 8) {
                        Image(systemName: "exclamationmark.triangle.fill")
                            .foregroundStyle(SysPalette.warning)
                        Text(msg)
                            .font(.system(size: 11.5))
                            .foregroundStyle(.secondary)
                        Spacer()
                    }
                    .padding(10)
                    .background(SysPalette.warning.opacity(0.10), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                }

                // Filter & Search Toolbar
                HStack(spacing: 10) {
                    HStack(spacing: 6) {
                        Image(systemName: "magnifyingglass")
                            .foregroundStyle(.secondary)
                        TextField("Filter app, daemon, PID, interface…", text: $searchText)
                            .textFieldStyle(.plain)
                            .font(.system(size: 12.5))
                        if !searchText.isEmpty {
                            Button { searchText = "" } label: {
                                Image(systemName: "xmark.circle.fill")
                                    .foregroundStyle(.tertiary)
                            }
                            .buttonStyle(.plain)
                        }
                    }
                    .padding(.horizontal, 11)
                    .padding(.vertical, 7)
                    .adaptiveGlass(in: Capsule())

                    Picker("Filter", selection: $filter) {
                        ForEach(AppTrafficFilter.allCases) { f in
                            Text(f.rawValue).tag(f)
                        }
                    }
                    .pickerStyle(.segmented)
                    .frame(width: 280)

                    Menu {
                        ForEach(AppSortKey.allCases) { key in
                            Button {
                                sortKey = key
                            } label: {
                                HStack {
                                    Text(key.rawValue)
                                    if sortKey == key { Image(systemName: "checkmark") }
                                }
                            }
                        }
                    } label: {
                        Label("Sort: \(sortKey.rawValue)", systemImage: "arrow.up.arrow.down")
                            .font(.system(size: 12, weight: .medium))
                    }
                    .adaptiveGlassButtonStyle()
                }

                // Table Card
                GlassCard(padding: 12) {
                    VStack(spacing: 0) {
                        // Column Header
                        HStack {
                            Text("Application / Process").frame(maxWidth: .infinity, alignment: .leading)
                            Text("Type").frame(width: 78, alignment: .center)
                            Text("Interface").frame(width: 66, alignment: .center)
                            Text("Download").frame(width: 88, alignment: .trailing)
                            Text("Upload").frame(width: 84, alignment: .trailing)
                            Text("Session").frame(width: 74, alignment: .trailing)
                            Text("Sockets").frame(width: 56, alignment: .trailing)
                        }
                        .font(.system(size: 10.5, weight: .semibold))
                        .foregroundStyle(.secondary)
                        .padding(.horizontal, 12)
                        .padding(.vertical, 8)

                        Divider().opacity(0.35)

                        ScrollView {
                            LazyVStack(spacing: 3) {
                                if apps.isEmpty {
                                    VStack(spacing: 8) {
                                        Image(systemName: "antenna.radiowaves.left.and.right.slash")
                                            .font(.system(size: 28))
                                            .foregroundStyle(.tertiary)
                                        Text("No matching network processes right now")
                                            .font(.system(size: 13))
                                            .foregroundStyle(.secondary)
                                    }
                                    .frame(maxWidth: .infinity)
                                    .padding(.vertical, 48)
                                } else {
                                    ForEach(apps) { app in
                                        appRow(app, maxSpeed: maxSpeed, isSelected: selectedAppID == app.id)
                                            .onTapGesture {
                                                withAnimation(.smooth(duration: 0.25)) {
                                                    selectedAppID = (selectedAppID == app.id) ? nil : app.id
                                                }
                                            }
                                    }
                                }
                            }
                            .padding(.vertical, 6)
                        }
                    }
                }
            }
            .padding(.leading, 22)
            .padding(.trailing, selectedApp == nil ? 22 : 0)
            .padding(.bottom, 22)
            .padding(.top, 8)

            // Slide-over Inspector
            if let app = selectedApp {
                inspectorPane(app)
                    .frame(width: 300)
                    .padding(.trailing, 20)
                    .padding(.bottom, 22)
                    .padding(.top, 8)
                    .transition(.move(edge: .trailing).combined(with: .opacity))
            }
        }
        .confirmationDialog(
            "Terminate \(confirmTerminateApp?.name ?? "process")?",
            isPresented: Binding(
                get: { confirmTerminateApp != nil },
                set: { if !$0 { confirmTerminateApp = nil } }
            ),
            titleVisibility: .visible
        ) {
            if let target = confirmTerminateApp {
                Button("Terminate Process (PID \(target.pid))", role: .destructive) {
                    if target.pid > 0 {
                        kill(target.pid, SIGTERM)
                    }
                    confirmTerminateApp = nil
                }
            }
            Button("Cancel", role: .cancel) { confirmTerminateApp = nil }
        }
    }

    private func appRow(_ app: NetworkAppEntry, maxSpeed: Double, isSelected: Bool) -> some View {
        let ratio = min(max(app.totalSpeedBps / maxSpeed, 0), 1)
        return ZStack(alignment: .leading) {
            // Subtle live traffic bar behind active rows
            if ratio > 0.02 {
                GeometryReader { geo in
                    RoundedRectangle(cornerRadius: 9, style: .continuous)
                        .fill(
                            LinearGradient(
                                colors: [SysPalette.download.opacity(0.14), SysPalette.upload.opacity(0.05)],
                                startPoint: .leading,
                                endPoint: .trailing
                            )
                        )
                        .frame(width: geo.size.width * ratio)
                }
            }

            HStack(spacing: 8) {
                HStack(spacing: 9) {
                    Image(nsImage: store.icon(for: app.pid, bundleID: app.bundleIdentifier))
                        .resizable()
                        .aspectRatio(contentMode: .fit)
                        .frame(width: 24, height: 24)
                        .clipShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
                    VStack(alignment: .leading, spacing: 1) {
                        Text(app.name)
                            .font(.system(size: 12, weight: .semibold))
                            .lineLimit(1)
                        Text("PID \(app.pid)")
                            .font(.system(size: 9.5))
                            .foregroundStyle(.tertiary)
                            .monospacedDigit()
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)

                Group {
                    if app.isSystemDaemon {
                        tag("Daemon", SysPalette.warning)
                    } else if app.isBackground {
                        tag("Background", SysPalette.upload)
                    } else {
                        tag("App", SysPalette.wifi)
                    }
                }
                .frame(width: 78, alignment: .center)

                Text(app.interfaceName)
                    .font(.system(size: 10.5, weight: .medium))
                    .foregroundStyle(.secondary)
                    .frame(width: 66, alignment: .center)

                Text(ByteFormatter.speed(app.downloadBytesPerSec, unit: store.speedUnit))
                    .font(.system(size: 11.5, weight: app.downloadBytesPerSec > 0 ? .semibold : .regular, design: .rounded))
                    .monospacedDigit()
                    .foregroundStyle(app.downloadBytesPerSec > 0 ? SysPalette.download : .secondary)
                    .frame(width: 88, alignment: .trailing)

                Text(ByteFormatter.speed(app.uploadBytesPerSec, unit: store.speedUnit))
                    .font(.system(size: 11.5, weight: app.uploadBytesPerSec > 0 ? .semibold : .regular, design: .rounded))
                    .monospacedDigit()
                    .foregroundStyle(app.uploadBytesPerSec > 0 ? SysPalette.upload : .secondary)
                    .frame(width: 84, alignment: .trailing)

                Text(ByteFormatter.bytes(app.totalSessionBytes))
                    .font(.system(size: 11))
                    .monospacedDigit()
                    .foregroundStyle(.secondary)
                    .frame(width: 74, alignment: .trailing)

                Text("\(app.connectionCount)")
                    .font(.system(size: 11, weight: .semibold))
                    .monospacedDigit()
                    .foregroundStyle(app.connectionCount > 0 ? .primary : .tertiary)
                    .frame(width: 56, alignment: .trailing)
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 7)
        }
        .background(
            isSelected ? SysPalette.wifi.opacity(0.18) : Color.primary.opacity(0.025),
            in: RoundedRectangle(cornerRadius: 9, style: .continuous)
        )
        .overlay(
            RoundedRectangle(cornerRadius: 9, style: .continuous)
                .strokeBorder(isSelected ? SysPalette.wifi.opacity(0.45) : Color.clear, lineWidth: 1)
        )
        .contentShape(Rectangle())
    }

    private func inspectorPane(_ app: NetworkAppEntry) -> some View {
        GlassCard(padding: 16, tint: SysPalette.wifi) {
            VStack(alignment: .leading, spacing: 14) {
                HStack(spacing: 10) {
                    Image(nsImage: store.icon(for: app.pid, bundleID: app.bundleIdentifier))
                        .resizable()
                        .aspectRatio(contentMode: .fit)
                        .frame(width: 38, height: 38)
                        .clipShape(RoundedRectangle(cornerRadius: 9, style: .continuous))
                    VStack(alignment: .leading, spacing: 1) {
                        Text(app.name)
                            .font(.system(size: 14, weight: .bold))
                            .lineLimit(1)
                        Text("PID \(app.pid) • \(app.isBackground ? "Background" : "Foreground")")
                            .font(.system(size: 10.5))
                            .foregroundStyle(.secondary)
                    }
                    Spacer()
                    Button {
                        withAnimation(.smooth(duration: 0.2)) { selectedAppID = nil }
                    } label: {
                        Image(systemName: "xmark")
                            .font(.system(size: 11, weight: .bold))
                    }
                    .adaptiveGlassButtonStyle()
                    .controlSize(.mini)
                }

                VStack(spacing: 6) {
                    MetricMiniRow(label: "Live Download", value: ByteFormatter.speed(app.downloadBytesPerSec, unit: store.speedUnit), valueColor: SysPalette.download)
                    MetricMiniRow(label: "Live Upload", value: ByteFormatter.speed(app.uploadBytesPerSec, unit: store.speedUnit), valueColor: SysPalette.upload)
                    MetricMiniRow(label: "Session Total", value: ByteFormatter.bytes(app.totalSessionBytes))
                    MetricMiniRow(label: "Lifetime In/Out", value: "\(ByteFormatter.bytes(app.totalBytesIn)) / \(ByteFormatter.bytes(app.totalBytesOut))")
                    MetricMiniRow(label: "Interface", value: app.interfaceName)
                }

                if let bundle = app.bundleIdentifier {
                    Text(bundle)
                        .font(.system(size: 10, design: .monospaced))
                        .foregroundStyle(.tertiary)
                        .lineLimit(2)
                }

                HStack(spacing: 8) {
                    if let path = app.executablePath {
                        Button("Reveal") {
                            NSWorkspace.shared.activateFileViewerSelecting([URL(fileURLWithPath: path)])
                        }
                        .adaptiveGlassButtonStyle()
                        .controlSize(.small)
                    }
                    Button("Copy PID") {
                        NSPasteboard.general.clearContents()
                        NSPasteboard.general.setString("\(app.pid)", forType: .string)
                    }
                    .adaptiveGlassButtonStyle()
                    .controlSize(.small)
                    Spacer()
                    if app.pid > 0 {
                        Button("Quit", role: .destructive) {
                            confirmTerminateApp = app
                        }
                        .adaptiveGlassButtonStyle()
                        .controlSize(.small)
                    }
                }

                Divider().opacity(0.3)

                Text("Remote Connections (\(app.connections.count))")
                    .font(.system(size: 11.5, weight: .semibold))
                    .foregroundStyle(.secondary)

                ScrollView {
                    if app.connections.isEmpty {
                        Text("No open IPv4/IPv6 socket details reported by lsof.")
                            .font(.system(size: 11))
                            .foregroundStyle(.tertiary)
                            .padding(.top, 8)
                    } else {
                        VStack(alignment: .leading, spacing: 6) {
                            ForEach(app.connections) { conn in
                                VStack(alignment: .leading, spacing: 2) {
                                    HStack {
                                        Text(conn.proto)
                                            .font(.system(size: 9.5, weight: .bold))
                                            .foregroundStyle(SysPalette.wifi)
                                        Text(conn.state)
                                            .font(.system(size: 9.5, weight: .medium))
                                            .foregroundStyle(conn.state == "ESTABLISHED" ? SysPalette.healthy : .secondary)
                                        Spacer()
                                    }
                                    Text(conn.remoteEndpoint)
                                        .font(.system(size: 10.5, design: .monospaced))
                                        .foregroundStyle(.primary)
                                        .lineLimit(1)
                                    Text("Local: \(conn.localEndpoint)")
                                        .font(.system(size: 9.5, design: .monospaced))
                                        .foregroundStyle(.tertiary)
                                        .lineLimit(1)
                                }
                                .padding(8)
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .background(Color.primary.opacity(0.04), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
                            }
                        }
                    }
                }
            }
        }
    }

    private func tag(_ title: String, _ color: Color) -> some View {
        Text(title)
            .font(.system(size: 9.5, weight: .semibold))
            .foregroundStyle(color)
            .padding(.horizontal, 7)
            .padding(.vertical, 2.5)
            .background(color.opacity(0.15), in: Capsule())
    }
}
