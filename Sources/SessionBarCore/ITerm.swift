import Foundation

/// Brings an iTerm2 session to the front by its terminal device.
public enum ITerm {
    public enum Outcome: Equatable {
        case focused
        case notFound
        case failed(String)
    }

    public static func script(tty: String) -> String {
        let device = tty.hasPrefix("/dev/") ? tty : "/dev/\(tty)"
        return """
        tell application "iTerm2"
            repeat with w in windows
                repeat with t in tabs of w
                    repeat with s in sessions of t
                        if tty of s is "\(device)" then
                            select w
                            select t
                            select s
                            activate
                            return "focused"
                        end if
                    end repeat
                end repeat
            end repeat
            return "missing"
        end tell
        """
    }

    /// Must run on the main thread. The first use asks for permission to control iTerm2.
    public static func focus(tty: String) -> Outcome {
        guard tty.allSatisfy({ $0.isLetter || $0.isNumber || $0 == "/" }) else { return .failed("bad tty \(tty)") }
        var error: NSDictionary?
        let result = NSAppleScript(source: script(tty: tty))?.executeAndReturnError(&error)
        if let error {
            return .failed((error[NSAppleScript.errorMessage] as? String) ?? "AppleScript error")
        }
        return result?.stringValue == "focused" ? .focused : .notFound
    }
}
