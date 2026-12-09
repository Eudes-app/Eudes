import SwiftUI
import UniformTypeIdentifiers

/// Vue des réglages de sauvegarde (issue #112).
/// Option A : export chiffré AES-256-GCM par mot de passe fort avec jauge d'entropie.
/// Option B : sauvegarde iCloud native (CloudKit standard, pas de E2EE), désactivée par défaut avec consentement éclairé.
struct BackupSettingsView: View {
    @EnvironmentObject private var store: AppStore
    @StateObject private var cloudKit = CloudKitBackup()
    @State private var showExportSheet = false
    @State private var showImportPicker = false
    @State private var showConsentSheet = false
    @State private var exportPassword = ""
    @State private var confirmPassword = ""
    @State private var exportError: String?
    @State private var importPassword = ""
    @State private var importURL: URL?
    @State private var showImportConfirm = false
    @State private var importPreview: AppData?
    @State private var showAlert = false
    @State private var alertMessage = ""

    var body: some View {
        List {
            // ===== Option B : iCloud natif =====
            Section("ICLOUD (OPTION B)") {
                HStack {
                    Image(systemName: "icloud")
                        .foregroundStyle(Palette.ink)
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Sauvegarde iCloud")
                        Text("CloudKit standard — chiffrement Apple, clés détenues par Apple. Pas de E2EE.")
                            .font(.caption)
                            .foregroundStyle(Palette.muted)
                    }
                    Spacer()
                    Toggle("", isOn: Binding(
                        get: { cloudKit.isEnabled },
                        set: { newValue in
                            if newValue {
                                showConsentSheet = true
                            } else {
                                cloudKit.disable()
                            }
                        }
                    ))
                    .labelsHidden()
                }
                HStack {
                    Text("État")
                    Spacer()
                    Text(cloudKit.state.rawValue)
                        .font(.caption)
                        .foregroundStyle(Palette.muted)
                        .multilineTextAlignment(.trailing)
                }
            }

            // ===== Option A : Export chiffré =====
            Section("EXPORT CHIFFRÉ (OPTION A)") {
                Button {
                    exportPassword = ""
                    confirmPassword = ""
                    exportError = nil
                    showExportSheet = true
                } label: {
                    Label("Exporter l'historique chiffré", systemImage: "square.and.arrow.down")
                }
                Button {
                    showImportPicker = true
                } label: {
                    Label("Restaurer depuis un export", systemImage: "square.and.arrow.up")
                }
            }

            // ===== Modèle de menace =====
            Section("À PROPOS DU MODÈLE DE MENACE") {
                Label {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Option A — Export chiffré")
                        Text("E2EE : la clé dérive de votre mot de passe, jamais transmise. Fichier illisible sans le mot de passe.")
                            .font(.caption)
                            .foregroundStyle(Palette.muted)
                    }
                } icon: {
                    Image(systemName: "lock.shield")
                        .foregroundStyle(Palette.muted)
                }
                Label {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Option B — iCloud natif")
                        Text("Chiffrement Apple standard : protégé contre un tiers, pas contre Apple. Restauration automatique sur nouvel appareil.")
                            .font(.caption)
                            .foregroundStyle(Palette.muted)
                    }
                } icon: {
                    Image(systemName: "icloud")
                        .foregroundStyle(Palette.muted)
                }
            }
        }
        .navigationTitle("Sauvegarde")
        .sheet(isPresented: $showExportSheet) { exportSheet }
        .sheet(isPresented: $showConsentSheet) { consentSheet }
        .fileImporter(isPresented: $showImportPicker, allowedContentTypes: [.data]) { result in
            if case .success(let url) = result { importURL = url }
        }
        .alert(alertMessage, isPresented: $showAlert) {
            Button("OK", role: .cancel) {}
        }
    }

    // MARK: - Feuille d'export chiffré avec jauge d'entropie

    private var exportSheet: some View {
        NavigationStack {
            Form {
                Section {
                    SecureField("Mot de passe", text: $exportPassword)
                        .textContentType(.newPassword)
                    SecureField("Confirmer le mot de passe", text: $confirmPassword)
                        .textContentType(.newPassword)
                } header: {
                    Text("Le fichier sera chiffré AES-256-GCM avec ce mot de passe.")
                }

                // Jauge d'entropie en temps réel
                Section("ENTROPIE DU MOT DE PASSE") {
                    EntropyGauge(password: exportPassword)
                }

                if let error = exportError {
                    Section {
                        Text(error).foregroundStyle(Palette.warningText)
                    }
                }

                Section {
                    Text("Mot de passe oublié = export irrécupérable. Eudes ne le conserve pas.")
                        .font(.caption)
                        .foregroundStyle(Palette.warningText)
                }
            }
            .navigationTitle("Exporter chiffré")
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Annuler") { showExportSheet = false }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Chiffrer et exporter") { Task { await performExport() } }
                        .disabled(exportPassword != confirmPassword || exportPassword.isEmpty)
                }
            }
        }
    }

    // MARK: - Feuille de consentement iCloud

    private var consentSheet: some View {
        NavigationStack {
            VStack(spacing: 20) {
                Image(systemName: "icloud.and.arrow.up")
                    .font(.system(size: 48))
                    .foregroundStyle(Palette.ink)
                Text("Activer la sauvegarde iCloud ?")
                    .font(.title2.bold())
                Text("Vos conversations seront sauvegardées sur iCloud via CloudKit. Attention : il ne s'agit pas d'un chiffrement de bout en bout — Apple détient les clés de chiffrement. Un nouvel appareil pourra restaurer automatiquement.")
                    .font(.body)
                    .foregroundStyle(Palette.muted)
                    .multilineTextAlignment(.center)
                Text("Alternative : utilisez l'export chiffré (Option A) pour un chiffrement de bout en bout par mot de passe.")
                    .font(.caption)
                    .foregroundStyle(Palette.muted)
                    .multilineTextAlignment(.center)
                Spacer()
                Button("J'ai compris, activer iCloud") {
                    Task {
                        try? await cloudKit.enable()
                        showConsentSheet = false
                    }
                }
                .buttonStyle(PrimaryButtonStyle())
                Button("Annuler") { showConsentSheet = false }
                    .foregroundStyle(Palette.muted)
            }
            .padding()
            .navigationTitle("Sauvegarde iCloud")
            .navigationBarTitleDisplayMode(.inline)
        }
    }

    // MARK: - Actions

    private func performExport() async {
        guard exportPassword == confirmPassword, !exportPassword.isEmpty else {
            exportError = "Les mots de passe ne correspondent pas."
            return
        }
        let entropy = PasswordEntropy.bits(exportPassword)
        guard entropy >= EncryptedBackup.minimumEntropyBits else {
            exportError = "Mot de passe trop faible (minimum \(Int(EncryptedBackup.minimumEntropyBits)) bits d'entropie)."
            return
        }
        do {
            let jsonData = try JSONEncoder().encode(store.data)
            let encrypted = try EncryptedBackup.encrypt(jsonData: jsonData, password: exportPassword)
            // Partage via UIActivityViewController
            await MainActor.run {
                let tempURL = FileManager.default.temporaryDirectory
                    .appendingPathComponent(EncryptedBackup.suggestedFileName())
                try? encrypted.write(to: tempURL)
                let activityVC = UIActivityViewController(activityItems: [tempURL], applicationActivities: nil)
                if let scene = UIApplication.shared.connectedScenes.first as? UIWindowScene,
                   let rootVC = scene.windows.first?.rootViewController {
                    rootVC.present(activityVC, animated: true)
                }
                showExportSheet = false
            }
        } catch {
            exportError = error.localizedDescription
        }
    }
}

// MARK: - Jauge d'entropie visuelle

/// Jauge visuelle de l'entropie du mot de passe : 3 segments colorés selon le niveau.
struct EntropyGauge: View {
    let password: String

    private var bits: Double { PasswordEntropy.bits(password) }
    private var strength: PasswordEntropy.Strength { PasswordEntropy.strength(password) }

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 3) {
                ForEach(1...3, id: \.self) { index in
                    Capsule()
                        .fill(segmentColor(index))
                        .frame(height: 5)
                }
            }
            HStack {
                Text("Entropie : \(Int(bits)) bits")
                    .font(.caption)
                    .foregroundStyle(Palette.muted)
                Spacer()
                Text(strength.label)
                    .font(.caption.bold())
                    .foregroundStyle(strengthColor)
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Entropie du mot de passe : \(Int(bits)) bits, niveau \(strength.label)")
    }

    private func segmentColor(_ index: Int) -> Color {
        switch strength {
        case .weak: return index == 1 ? Color.red : Palette.track
        case .medium: return index <= 2 ? Color.yellow : Palette.track
        case .strong: return Color.green
        }
    }

    private var strengthColor: Color {
        switch strength {
        case .weak: return .red
        case .medium: return .yellow
        case .strong: return .green
        }
    }
}
