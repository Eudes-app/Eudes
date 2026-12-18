import Foundation
import UIKit

/// Instantané des conditions de l'appareil utiles au garde-fou thermique et batterie.
struct DeviceConditionSnapshot: Equatable {
    var thermalState: ProcessInfo.ThermalState
    var lowPowerModeEnabled: Bool
    /// Niveau de batterie entre 0 et 1, `nil` quand iOS ne le communique pas.
    var batteryLevel: Float?
    var isCharging: Bool

    init(thermalState: ProcessInfo.ThermalState, lowPowerModeEnabled: Bool = false,
         batteryLevel: Float? = nil, isCharging: Bool = false) {
        self.thermalState = thermalState
        self.lowPowerModeEnabled = lowPowerModeEnabled
        self.batteryLevel = batteryLevel
        self.isCharging = isCharging
    }

    static let nominal = DeviceConditionSnapshot(thermalState: .nominal)
}

/// Source des conditions de l'appareil, remplaçable dans les tests unitaires.
@MainActor
protocol DeviceConditionsProviding: AnyObject {
    var snapshot: DeviceConditionSnapshot { get }
    func observeChanges(_ onChange: @escaping @MainActor (DeviceConditionSnapshot) -> Void)
}

/// Implémentation système : `ProcessInfo` pour la chaleur et l'économie d'énergie,
/// `UIDevice` pour le niveau et l'état de charge de la batterie.
@MainActor
final class SystemDeviceConditions: DeviceConditionsProviding {
    private let processInfo: ProcessInfo
    private let device: UIDevice
    private let center: NotificationCenter
    private var observerTokens: [NSObjectProtocol] = []
    private var onChange: (@MainActor (DeviceConditionSnapshot) -> Void)?

    init(processInfo: ProcessInfo = .processInfo, device: UIDevice = .current,
         center: NotificationCenter = .default) {
        self.processInfo = processInfo
        self.device = device
        self.center = center
        device.isBatteryMonitoringEnabled = true
    }

    var snapshot: DeviceConditionSnapshot {
        let level: Float? = device.batteryLevel >= 0 ? device.batteryLevel : nil
        let charging = device.batteryState == .charging || device.batteryState == .full
        return DeviceConditionSnapshot(thermalState: processInfo.thermalState,
                                       lowPowerModeEnabled: processInfo.isLowPowerModeEnabled,
                                       batteryLevel: level,
                                       isCharging: charging)
    }

    func observeChanges(_ onChange: @escaping @MainActor (DeviceConditionSnapshot) -> Void) {
        self.onChange = onChange
        guard observerTokens.isEmpty else { return }
        let names: [Notification.Name] = [
            ProcessInfo.thermalStateDidChangeNotification,
            Notification.Name.NSProcessInfoPowerStateDidChange,
            UIDevice.batteryLevelDidChangeNotification,
            UIDevice.batteryStateDidChangeNotification
        ]
        for name in names {
            let token = center.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
                Task { @MainActor [weak self] in
                    guard let self else { return }
                    self.onChange?(self.snapshot)
                }
            }
            observerTokens.append(token)
        }
    }

    deinit {
        for token in observerTokens { center.removeObserver(token) }
    }
}

/// Décide ce que le garde-fou affiche et interrompt selon l'état du téléphone.
/// La logique est pure pour être testée sans `ProcessInfo` ni `UIDevice`.
enum LocalThermalGuard {
    /// Seuil de batterie faible, hors charge.
    static let lowBatteryThreshold: Float = 0.20
    static let criticalMessage =
        "L’iPhone est trop chaud : le modèle local est arrêté. Laisse-le refroidir avant de relancer."

    enum Trigger: Equatable {
        case thermalSerious, thermalCritical, lowPowerMode, lowBattery
    }

    enum Severity: Equatable {
        case inactive, nominal, fair, warning, critical
    }

    struct Alternative: Equatable {
        enum Destination: Equatable {
            case apple
            case server(UUID)
        }

        let destination: Destination
        let name: String

        var buttonTitle: String {
            switch destination {
            case .apple: return "Utiliser le modèle Apple"
            case .server: return name.isEmpty ? "Utiliser un serveur" : "Utiliser \(name)"
            }
        }
    }

    struct State: Equatable {
        let severity: Severity
        let triggers: [Trigger]
        let message: String?
        let reducesLoad: Bool
        let interruptsGeneration: Bool

        static let inactive = State(severity: .inactive, triggers: [], message: nil,
                                    reducesLoad: false, interruptsGeneration: false)

        var isVisible: Bool { severity == .warning || severity == .critical }
    }

    static func evaluate(conditions: DeviceConditionSnapshot,
                         isLocalGGUFActive: Bool) -> State {
        guard isLocalGGUFActive else { return .inactive }

        let critical = conditions.thermalState == .critical
        let serious = conditions.thermalState == .serious
        let batteryLevel = conditions.batteryLevel.flatMap { $0 >= 0 ? $0 : nil }
        let lowBattery = (batteryLevel.map { $0 <= lowBatteryThreshold } ?? false) && !conditions.isCharging

        var triggers: [Trigger] = []
        if critical { triggers.append(.thermalCritical) }
        else if serious { triggers.append(.thermalSerious) }
        if conditions.lowPowerModeEnabled { triggers.append(.lowPowerMode) }
        if lowBattery { triggers.append(.lowBattery) }

        if critical {
            return State(severity: .critical, triggers: triggers, message: criticalMessage,
                         reducesLoad: true, interruptsGeneration: true)
        }

        guard !triggers.isEmpty else {
            return State(severity: conditions.thermalState == .fair ? .fair : .nominal,
                         triggers: [], message: nil, reducesLoad: false, interruptsGeneration: false)
        }

        let reducesLoad = serious || conditions.lowPowerModeEnabled
        var reasons: [String] = []
        if serious { reasons.append("l’iPhone chauffe") }
        if conditions.lowPowerModeEnabled { reasons.append("le mode économie d’énergie est actif") }
        if lowBattery {
            let percent = Int(((batteryLevel ?? 0) * 100).rounded())
            reasons.append("la batterie est faible (\(percent) %)")
        }
        let prefix = reasons.joined(separator: ", ")
        let capitalized = String(prefix.prefix(1)).uppercased() + String(prefix.dropFirst())
        let message: String
        if reducesLoad {
            message = "\(capitalized) : la génération locale est ralentie et raccourcie."
        } else {
            message = "\(capitalized) : branche le chargeur ou privilégie un autre moteur."
        }
        return State(severity: .warning, triggers: triggers, message: message,
                     reducesLoad: reducesLoad, interruptsGeneration: false)
    }

    /// Propose le modèle Apple s'il est disponible, sinon le premier serveur configuré.
    static func alternative(appleAvailable: Bool, servers: [ServerProfile]) -> Alternative? {
        if appleAvailable { return Alternative(destination: .apple, name: "Modèle Apple") }
        guard let server = servers.first else { return nil }
        let name = server.name.trimmingCharacters(in: .whitespacesAndNewlines)
        return Alternative(destination: .server(server.id),
                           name: name.isEmpty ? "Serveur configuré" : name)
    }
}
