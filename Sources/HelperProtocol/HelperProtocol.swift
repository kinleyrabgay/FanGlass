import Foundation

public enum HelperInfo {
    public static let label = "com.fanglass.helper"
    /// Bump whenever the helper changes, so the app offers to update it.
    public static let version = 2
    /// The helper hands fans back to macOS if the app is silent this long.
    public static let leaseSeconds: TimeInterval = 10
}

@objc public protocol FanHelperProtocol {
    func version(reply: @escaping (Int) -> Void)
    /// Sets one RPM per fan and renews the lease. Replies with an error message, if any,
    /// and whether the overheat protection is forcing maximum speed.
    func apply(rpms: [Double], reply: @escaping (String?, Bool) -> Void)
    /// Hands all fans back to macOS.
    func release(reply: @escaping (String?) -> Void)
}
