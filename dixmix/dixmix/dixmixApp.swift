//
//  dixmixApp.swift
//  dixmix
//
//  Headless menu-bar app: boots a local MCP server on 127.0.0.1:11476 and reads
//  the Apple Music library natively. Modeled on peek's PeekApp.
//

import SwiftUI
import AppKit

final class AppDelegate: NSObject, NSApplicationDelegate {
    func applicationDidFinishLaunching(_ notification: Notification) {
        // Touch the shared state so the MCP server + token bootstrap runs at
        // launch even before the menu is opened.
        _ = AppState.shared
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool {
        false
    }
}

@main
struct dixmixApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var appDelegate
    @StateObject private var app = AppState.shared

    var body: some Scene {
        MenuBarExtra {
            MenuContents(app: app)
        } label: {
            MenuBarLabel(app: app)
        }
        .menuBarExtraStyle(.menu)

        Settings {
            StatusView()
                .environmentObject(app)
        }
    }
}

private struct MenuBarLabel: View {
    @ObservedObject var app: AppState

    var body: some View {
        // Filled note-list when the MCP server is listening, hollow note when not.
        Image(systemName: app.mcpRunning ? "music.note.list" : "music.note")
    }
}

private struct MenuContents: View {
    @ObservedObject var app: AppState
    @Environment(\.openSettings) private var openSettings

    var body: some View {
        Group {
            Section("MCP") {
                if app.mcpRunning, let port = app.mcpPort {
                    Text("Listening on 127.0.0.1:\(String(port))")
                } else if let err = app.mcpError {
                    Text(err)
                } else {
                    Text("Starting…")
                }
            }

            if let status = app.status {
                Divider()
                Text(status)
            }

            Divider()

            Button("Copy MCP token") { app.copyMCPToken() }
            Button("Copy Claude Code config") { app.copyClaudeCodeConfig() }
            Button("Test MCP connection") { Task { await app.testMCPConnection() } }

            Divider()

            Toggle("Launch at Login", isOn: Binding(
                get: { app.launchAtLogin },
                set: { app.setLaunchAtLogin($0) }
            ))

            Button("Settings…") {
                openSettings()
                NSApp.activate(ignoringOtherApps: true)
            }
            .keyboardShortcut(",")

            Button("Quit dixmix") { NSApplication.shared.terminate(nil) }
                .keyboardShortcut("q")
        }
    }
}
