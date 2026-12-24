import Foundation

enum SendReceiptState: String, Codable, Sendable {
    case completed, failed, interrupted, unknown
    var label: String {
        switch self {
        case .completed: return "Terminé"
        case .failed: return "Échoué"
        case .interrupted: return "Interrompu"
        case .unknown: return "Inconnu"
        }
    }
}

enum SendReceiptTransport: String, Codable, Sendable {
    case onDevice, https, httpLocal
}

enum SendReceiptDestination: String, Codable, Sendable {
    case appleOnDevice, localGGUF, remoteServer
}

struct SendReceipt: Codable, Equatable, Sendable {
    var destination: SendReceiptDestination
    var transport: SendReceiptTransport
    var state: SendReceiptState
    var historyMessageCount: Int
    var estimatedHistoryTokens: Int?
    var hasInstructions: Bool
    var imageCount: Int
    var documentCount: Int
    var webSearchPerformed: Bool
    var webSourceCount: Int?
    var createdAt: Date
}
