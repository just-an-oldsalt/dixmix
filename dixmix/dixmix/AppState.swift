import SwiftUI
import AppKit
import Combine

/// Shared app state for the headless menu-bar app. Modeled on peek's
/// `AppState`, trimmed to the MCP lifecycle: it builds the ``MCPServer``, wires
/// the ``DixmixMCPDelegate``, ensures a Keychain bearer token exists, and starts
/// the loopback listener on 11476.
@MainActor
final class AppState: ObservableObject {
    static let shared = AppState()

    @Published private(set) var mcpPort: UInt16?
    @Published private(set) var mcpToken: String?
    @Published private(set) var mcpError: String?
    @Published private(set) var mcpRunning = false
    @Published private(set) var status: String?

    /// Reflects the actual `SMAppService.mainApp` registration state.
    @Published private(set) var launchAtLogin: Bool = LaunchAtLogin.isEnabled

    /// Trusted-client cache. Unused by Phase 1's read-only tool; kept for the
    /// Phase 2 library-write approval gate and surfaced to Settings.
    let approvals = AppApprovalStore()

    private let server: MCPServer
    private let delegate: DixmixMCPDelegate

    private init() {
        self.delegate = DixmixMCPDelegate()
        self.server = MCPServer()
        server.setDelegate(delegate)
        bootstrap()
    }

    private func bootstrap() {
        do {
            if try MCPTokenStore.currentToken() == nil {
                _ = try MCPTokenStore.generateAndStore()
            }
            mcpToken = try MCPTokenStore.currentToken()
        } catch {
            mcpError = "Token init failed: \(error.localizedDescription)"
            return
        }
        startServer()
    }

    func startServer() {
        guard !server.isRunning else { return }
        do {
            try server.start()
            mcpPort = server.actualPort
            mcpRunning = true
            mcpError = nil
        } catch {
            mcpError = "MCP start failed: \(error.localizedDescription)"
            mcpRunning = false
        }
    }

    func stopServer() {
        server.stop()
        mcpRunning = false
        mcpPort = nil
    }

    func regenerateMCPToken() {
        do {
            mcpToken = try MCPTokenStore.generateAndStore()
            status = "MCP token rotated — update your client config"
        } catch {
            status = "Token rotation failed: \(error.localizedDescription)"
        }
    }

    /// Toggle launch-at-login, then re-read the actual registration state (which
    /// can differ from the request, e.g. `.requiresApproval`). Logs on failure.
    func setLaunchAtLogin(_ on: Bool) {
        do {
            try LaunchAtLogin.set(on)
        } catch {
            status = "Launch at Login change failed: \(error.localizedDescription)"
            Log.info("launch-at-login set(\(on)) failed: \(error)")
        }
        launchAtLogin = LaunchAtLogin.isEnabled
    }

    func copyMCPToken() {
        guard let token = mcpToken else { return }
        let pb = NSPasteboard.general
        pb.clearContents()
        pb.setString(token, forType: .string)
        status = "MCP token copied to clipboard"
    }

    /// Streamable-HTTP MCP config JSON — the `.mcp.json` shape Claude Code reads.
    private func claudeCodeConfigJSON() -> String? {
        guard let token = mcpToken, let port = mcpPort else { return nil }
        return """
        {
          "mcpServers": {
            "dixmix": {
              "url": "http://127.0.0.1:\(port)",
              "headers": {
                "Authorization": "Bearer \(token)"
              }
            }
          }
        }
        """
    }

    func copyClaudeCodeConfig() {
        guard let snippet = claudeCodeConfigJSON() else {
            status = "MCP config not ready"
            return
        }
        let pb = NSPasteboard.general
        pb.clearContents()
        pb.setString(snippet, forType: .string)
        status = "Config copied for Claude Code"
    }

    /// In-process smoke test: drive an `initialize` through the server without a
    /// socket round-trip. Confirms the token + dispatch path are live.
    func testMCPConnection() async {
        guard let token = mcpToken, let port = mcpPort else {
            status = "Test failed: no token or port"
            return
        }
        let body = Data(#"{"jsonrpc":"2.0","id":1,"method":"initialize"}"#.utf8)
        let request = HTTPRequest(
            method: "POST",
            path: "/",
            headers: [
                "host": "127.0.0.1:\(port)",
                "authorization": "Bearer \(token)",
                "content-type": "application/json",
            ],
            body: body
        )
        let response = await server.handle(request: request)
        let bodyText = String(data: response.body, encoding: .utf8) ?? ""
        if response.status == 200, bodyText.contains("\"name\":\"dixmix\"") {
            status = "MCP test OK — server responded as dixmix"
        } else {
            status = "MCP test failed: HTTP \(response.status) — \(bodyText.prefix(120))"
        }
    }
}
