import Foundation

/// Login item status as reported by the system. The system owns this state, so users can also change it in
/// System Settings → General → Login Items.
public enum LaunchAtLoginStatus: Equatable, Sendable {
    case enabled
    case disabled
    /// Registered, but the user must allow it in System Settings → Login Items before it takes effect.
    case requiresApproval
    /// The system cannot find the app as a login item, e.g. an unbundled debug build.
    case unavailable
}

public protocol LoginItemRegistry: AnyObject {
    var status: LaunchAtLoginStatus { get }
    func register() throws
    func unregister() throws
    func refreshApplicationRegistration() -> Bool
    func setSessionLoginItem(_ enabled: Bool) -> Bool
}

public struct LaunchAtLoginState: Equatable, Sendable {
    public var status: LaunchAtLoginStatus
    public var errorDescription: String?

    public init(status: LaunchAtLoginStatus, errorDescription: String? = nil) {
        self.status = status
        self.errorDescription = errorDescription
    }

    // macOS also reports requiresApproval when the user revoked permission.
    public var isOn: Bool { status == .enabled }
    public var isRegistered: Bool { isOn || needsApproval }
    public var needsApproval: Bool { status == .requiresApproval }

    /// Registers or unregisters the app, then re-reads the status so the result always reflects the system.
    public static func set(_ enabled: Bool, using registry: LoginItemRegistry) -> LaunchAtLoginState {
        var current = LaunchAtLoginState(status: registry.status)
        guard current.isRegistered != enabled else { return current }
        var retried = false
        while true {
            do {
                try enabled ? registry.register() : registry.unregister()
                return LaunchAtLoginState(status: registry.status)
            } catch {
                current = LaunchAtLoginState(status: registry.status)
                guard current.isRegistered != enabled else { return current }
                let failure = error as NSError
                if isPermissionFailure(failure), !current.needsApproval {
                    // An in-place update may leave Launch Services with an old
                    // bundle record. Re-index just this copy and retry once.
                    if enabled, !retried, registry.refreshApplicationRegistration() {
                        retried = true
                        current = LaunchAtLoginState(status: registry.status)
                        if current.isRegistered { return current }
                        continue
                    }
                    // Same user-visible Login Items list. The system, not the
                    // success of a write, decides the final checkbox state.
                    if registry.setSessionLoginItem(enabled) {
                        return LaunchAtLoginState(status: registry.status)
                    }
                }
                current.errorDescription = failure.localizedDescription
                return current
            }
        }
    }

    private static func isPermissionFailure(_ error: NSError) -> Bool {
        let domains = [NSPOSIXErrorDomain, "SMAppServiceErrorDomain", "SMErrorDomain"]
        let denied = Int(POSIXError.Code.EPERM.rawValue)
        if domains.contains(error.domain), error.code == denied { return true }
        // Service Management may wrap the POSIX error in a framework error.
        guard let cause = error.userInfo[NSUnderlyingErrorKey] as? NSError else { return false }
        return cause.domain == NSPOSIXErrorDomain && cause.code == denied
    }
}
