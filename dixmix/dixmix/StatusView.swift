import SwiftUI

/// Tiny Settings/status pane for the headless app: shows the MCP server state
/// and the loopback endpoint, and offers token/config copy + a self-test.
struct StatusView: View {
    @EnvironmentObject private var app: AppState

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(spacing: 8) {
                Image(systemName: app.mcpRunning ? "music.note.list" : "music.note")
                Text("dixmix").font(.title2).bold()
            }

            GroupBox("MCP server") {
                VStack(alignment: .leading, spacing: 6) {
                    if app.mcpRunning, let port = app.mcpPort {
                        Label("Listening on 127.0.0.1:\(String(port))", systemImage: "checkmark.circle.fill")
                            .foregroundStyle(.green)
                    } else if let err = app.mcpError {
                        Label(err, systemImage: "exclamationmark.triangle.fill")
                            .foregroundStyle(.orange)
                    } else {
                        Label("Starting…", systemImage: "hourglass")
                    }
                    Text("Bearer-authenticated, loopback only. Exposes the read-only library_stats tool.")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(4)
            }

            HStack {
                Button("Copy token") { app.copyMCPToken() }
                Button("Copy Claude Code config") { app.copyClaudeCodeConfig() }
                Button("Test") { Task { await app.testMCPConnection() } }
            }

            Toggle("Launch at Login", isOn: Binding(
                get: { app.launchAtLogin },
                set: { app.setLaunchAtLogin($0) }
            ))

            if let status = app.status {
                Text(status).font(.footnote).foregroundStyle(.secondary)
            }
        }
        .padding(20)
        .frame(width: 420)
    }
}
