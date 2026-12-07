import Foundation
import Security

public enum HCIServiceIdentity {
    public static let machService = "local.mivoice.hci.capture"
    public static let helperIdentifier = "local.mivoice.hci.service"
    public static let clientIdentifier = "local.mivoice.control"
    public static let policyPath = "/Library/Application Support/MiVoice/HCIService/client.plist"
    public static let version = 1
    public static func requirement(identifier: String, codeHash: String) -> String? {
        guard [helperIdentifier, clientIdentifier].contains(identifier),
              codeHash.count == 40, codeHash.utf8.allSatisfy({ (48...57).contains($0) || (97...102).contains($0) }) else { return nil }
        return "identifier \"\(identifier)\" and cdhash H\"\(codeHash)\""
    }
}

public struct HCIClientPolicy: Codable {
    public let userID: UInt32
    public let clientCodeHash: String
    public init(userID: UInt32, clientCodeHash: String) { self.userID = userID; self.clientCodeHash = clientCodeHash }
    public var clientRequirement: String? {
        guard userID > 0 else { return nil }
        return HCIServiceIdentity.requirement(identifier: HCIServiceIdentity.clientIdentifier, codeHash: clientCodeHash)
    }
    public func allows(userID: UInt32) -> Bool { clientRequirement != nil && userID == self.userID }
}

@objc public protocol MiVoiceHCIServiceProtocol {
    func begin(reply: @escaping (Int, Bool, String) -> Void)
    func stop(reply: @escaping () -> Void)
}

@objc public protocol MiVoiceHCIPacketReceiver {
    func receive(_ packet: Data, reply: @escaping () -> Void)
    func status(_ message: String, ready: Bool)
}
