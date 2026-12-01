import AppKit
import Foundation

/// Thread-confined worker that pre-compiles and executes NSAppleScript off the main thread.
private final class AppleScriptRunner: @unchecked Sendable {
    private let queue = DispatchQueue(label: "com.local.tyni.applescript", qos: .userInteractive)
    private var cache: [String: NSAppleScript] = [:]

    struct RawOutcome: Sendable {
        let stringValue: String?
        let errorNumber: Int?
        let errorMessage: String?
    }

    func execute(cacheKey: String, source: String) async -> RawOutcome {
        await withCheckedContinuation { continuation in
            queue.async { [self] in
                let script: NSAppleScript
                if let cached = cache[cacheKey] {
                    script = cached
                } else if let compiled = NSAppleScript(source: source) {
                    var compileError: NSDictionary?
                    compiled.compileAndReturnError(&compileError)
                    if let compileError {
                        let code = compileError[NSAppleScript.errorNumber] as? Int
                        let msg = compileError[NSAppleScript.errorMessage] as? String
                        continuation.resume(returning: RawOutcome(stringValue: nil, errorNumber: code, errorMessage: msg ?? "Failed to compile AppleScript"))
                        return
                    }
                    cache[cacheKey] = compiled
                    script = compiled
                } else {
                    continuation.resume(returning: RawOutcome(stringValue: nil, errorNumber: nil, errorMessage: "Failed to create AppleScript"))
                    return
                }

                var errorInfo: NSDictionary?
                let result = script.executeAndReturnError(&errorInfo)
                if let errorInfo {
                    let code = errorInfo[NSAppleScript.errorNumber] as? Int
                    let msg = errorInfo[NSAppleScript.errorMessage] as? String
                    continuation.resume(returning: RawOutcome(stringValue: nil, errorNumber: code, errorMessage: msg ?? "AppleScript error"))
                } else {
                    continuation.resume(returning: RawOutcome(stringValue: result.stringValue, errorNumber: nil, errorMessage: nil))
                }
            }
        }
    }
}

/// Executes YouTube actions directly in the frontmost browser (Safari, Brave, Chrome, Arc, Edge, Vivaldi)
/// via pre-compiled Apple Events off the main thread.
@MainActor
final class AppleScriptBridge {
    private static let safariBundleID = "com.apple.Safari"
    private static let chromiumBundleIDs: Set<String> = [
        "com.brave.Browser",
        "com.google.Chrome",
        "company.thebrowser.Browser",
        "com.microsoft.edgemac",
        "com.vivaldi.Vivaldi"
    ]

    private let runner = AppleScriptRunner()

    enum ExecutionResult: Sendable, Equatable {
        case triggered
        case zapModeOn
        case zapModeOff
        case undone
        case nothingToUndo
        case notOnYouTube
        case unsupportedBrowser
        case typingFieldFocused
        case moveCursorFirst
        case busy
        case noHoveredCard
        case noMenuButton
        case permissionDenied(browserName: String, errorCode: Int)
        case jsFromAppleEventsDisabled(browserName: String)
        case error(String)
    }

    func trigger(action: BridgeAction) async -> ExecutionResult {
        guard let frontApp = NSWorkspace.shared.frontmostApplication,
              let bundleID = frontApp.bundleIdentifier else {
            return .unsupportedBrowser
        }
        let browserName = frontApp.localizedName ?? bundleID

        let js = YouTubeScript.makeJavaScript(for: action)
        let escapedJS = Self.escapeForAppleScript(js)

        let scriptSource: String
        if bundleID == Self.safariBundleID {
            scriptSource = """
            tell application "Safari"
                if (count of windows) is 0 then return "no_window"
                set tabURL to URL of current tab of front window
                if tabURL is missing value or tabURL does not contain "youtube.com" then return "not_youtube"
                return do JavaScript "\(escapedJS)" in current tab of front window
            end tell
            """
        } else if Self.chromiumBundleIDs.contains(bundleID) {
            scriptSource = """
            tell application id "\(bundleID)"
                if (count of windows) is 0 then return "no_window"
                set tabURL to URL of active tab of front window
                if tabURL is missing value or tabURL does not contain "youtube.com" then return "not_youtube"
                return execute active tab of front window javascript "\(escapedJS)"
            end tell
            """
        } else {
            return .unsupportedBrowser
        }

        let cacheKey = "\(bundleID):\(action.rawValue)"
        let outcome = await runner.execute(cacheKey: cacheKey, source: scriptSource)

        if let errMsg = outcome.errorMessage {
            if outcome.errorNumber == -1743 {
                return .permissionDenied(browserName: browserName, errorCode: -1743)
            }
            let lower = errMsg.lowercased()
            if lower.contains("javascript from apple events") || lower.contains("allow javascript") || lower.contains("turned off") {
                return .jsFromAppleEventsDisabled(browserName: browserName)
            }
            return .error(errMsg)
        }

        let value = outcome.stringValue ?? ""
        switch value {
        case "ok":
            return .triggered
        case "zap_mode_on":
            return .zapModeOn
        case "zap_mode_off":
            return .zapModeOff
        case "undone":
            return .undone
        case "nothing_to_undo":
            return .nothingToUndo
        case "not_youtube", "no_window":
            return .notOnYouTube
        case "typing_field":
            return .typingFieldFocused
        case "move_cursor_first":
            return .moveCursorFirst
        case "busy":
            return .busy
        case "no_hovered_card":
            return .noHoveredCard
        case "no_menu_button":
            return .noMenuButton
        default:
            return .error(value.isEmpty ? "No hovered video found" : value)
        }
    }

    private static func escapeForAppleScript(_ js: String) -> String {
        js
            .replacingOccurrences(of: "\\", with: "\\\\")
            .replacingOccurrences(of: "\"", with: "\\\"")
            .replacingOccurrences(of: "\r", with: " ")
            .replacingOccurrences(of: "\n", with: " ")
    }
}
