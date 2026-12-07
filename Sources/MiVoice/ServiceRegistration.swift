import Foundation
import ServiceManagement

enum ServiceRegistration {
    static let plistName = "local.mivoice.hci.capture.plist"
    static var service: SMAppService { .daemon(plistName: plistName) }
    static var statusText: String {
        switch service.status {
        case .enabled: return "后台采集：已启用"
        case .requiresApproval: return "后台采集：等待系统批准"
        case .notRegistered: return "后台采集：未启用"
        case .notFound: return "后台采集：服务文件未找到"
        @unknown default: return "后台采集：状态未知"
        }
    }
    static func register() throws { try service.register() }
    static func unregister() throws { try service.unregister() }
}
