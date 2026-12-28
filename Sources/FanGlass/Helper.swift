import Foundation
import HelperProtocol

struct HelperFailure: LocalizedError {
    let message: String
    var errorDescription: String? { message }
}

/// Talks to the root helper. The helper restores the fans if this connection drops.
@MainActor final class HelperClient {
    private var connection: NSXPCConnection?

    private func current() -> NSXPCConnection {
        if let connection { return connection }
        let new = NSXPCConnection(machServiceName: HelperInfo.label, options: .privileged)
        new.remoteObjectInterface = NSXPCInterface(with: FanHelperProtocol.self)
        new.invalidationHandler = { [weak self, weak new] in
            Task { @MainActor in if let self, self.connection === new { self.connection = nil } }
        }
        new.resume()
        connection = new
        return new
    }

    private func call<T: Sendable>(
        _ body: (FanHelperProtocol, CheckedContinuation<T, Error>) -> Void
    ) async throws -> T {
        let connection = current()
        return try await withCheckedThrowingContinuation { continuation in
            // XPC calls exactly one of the reply block and the error handler.
            let proxy = connection.remoteObjectProxyWithErrorHandler { continuation.resume(throwing: $0) }
            guard let helper = proxy as? FanHelperProtocol else {
                continuation.resume(throwing: HelperFailure(message: "Helper unavailable"))
                return
            }
            body(helper, continuation)
        }
    }

    func version() async throws -> Int {
        try await call { helper, done in helper.version { done.resume(returning: $0) } }
    }

    /// Returns whether overheat protection is active.
    func apply(_ rpms: [Double]) async throws -> Bool {
        try await call { helper, done in
            helper.apply(rpms: rpms) { error, hot in
                if let error { done.resume(throwing: HelperFailure(message: error)) } else { done.resume(returning: hot) }
            }
        }
    }

    func release() async throws {
        let _: Bool = try await call { helper, done in
            helper.release { error in
                if let error { done.resume(throwing: HelperFailure(message: error)) } else { done.resume(returning: true) }
            }
        }
    }

    func disconnect() {
        connection?.invalidate()
        connection = nil
    }
}

enum HelperInstaller {
    static func install() async throws {
        guard let helper = Bundle.main.url(forAuxiliaryExecutable: "fanglassd") else {
            throw HelperFailure(message: "Helper is missing from the app")
        }
        try await run("install-helper", [helper.path, "\(getuid())"],
                      prompt: "FanGlass needs to install its fan helper.")
    }

    static func uninstall() async throws {
        try await run("uninstall-helper", [], prompt: "FanGlass will remove its fan helper.")
    }

    /// Runs a bundled script as root after macOS asks for an administrator password.
    private static func run(_ script: String, _ arguments: [String], prompt: String) async throws {
        guard let url = Bundle.main.url(forResource: script, withExtension: "sh") else {
            throw HelperFailure(message: "\(script).sh is missing from the app")
        }
        let source = """
        on run argv
          set cmd to "/bin/sh"
          repeat with a in argv
            set cmd to cmd & " " & quoted form of a
          end repeat
          do shell script cmd with prompt "\(prompt)" with administrator privileges
        end run
        """
        try await Task.detached {
            let task = Process()
            task.executableURL = URL(fileURLWithPath: "/usr/bin/osascript")
            task.arguments = ["-e", source, url.path] + arguments
            let errors = Pipe()
            task.standardError = errors
            task.standardOutput = FileHandle.nullDevice
            try task.run()
            let data = errors.fileHandleForReading.readDataToEndOfFile()
            task.waitUntilExit()
            guard task.terminationStatus == 0 else {
                let text = String(decoding: data, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines)
                throw HelperFailure(message: text.contains("-128") ? "Cancelled" : text)
            }
        }.value
    }
}
