import SwiftUI
import UIKit
import XCTest
@testable import Eudes

/// Génère des captures d'écran déterministes des écrans clés en mode clair et sombre
/// dans `EUDES_SCREENSHOT_DIR` (ou un dossier temporaire en local).
/// Toutes les données utilisées ici sont strictement fictives (aucune donnée personnelle).
@MainActor
final class UIScreenshotTests: XCTestCase {
    private static let frameSize = CGSize(width: 393, height: 852)
    private static let renderScale: CGFloat = 2.0
    private static let fixedDate = Date(timeIntervalSince1970: 1_770_000_000)

    private struct Fixture {
        let directory: URL
        let suiteName: String
        let defaults: UserDefaults
        let server: ServerProfile
        let store: AppStore
        let emptyStore: AppStore
        let coordinator: AutoSortCoordinator

        func cleanUp() {
            defaults.removePersistentDomain(forName: suiteName)
            try? FileManager.default.removeItem(at: directory)
        }
    }

    func testCaptureKeyScreensLightAndDark() async throws {
        let outputDir = try screenshotOutputDirectory()
        let fixture = try makeFixture()
        defer { fixture.cleanUp() }

        let screens: [(String, AnyView)] = [
            ("01-chat-empty", AnyView(
                ZStack {
                    ThemeBackground()
                    ChatView(showAddServer: .constant(false), showConnection: .constant(false), covered: true)
                }
                .environmentObject(fixture.emptyStore)
            )),
            ("02-chat-conversation", AnyView(
                ZStack {
                    ThemeBackground()
                    ChatView(showAddServer: .constant(false), showConnection: .constant(false), covered: true)
                }
                .environmentObject(fixture.store)
            )),
            ("03-history", AnyView(
                HistoryView(transparentTop: true)
                    .environmentObject(fixture.store)
            )),
            ("04-settings", AnyView(
                SettingsView()
                    .environmentObject(fixture.store)
            )),
            ("05-server-editor", AnyView(
                ServerEditorView(profile: fixture.server)
                    .environmentObject(fixture.store)
            )),
            ("06-auto-sort-plan", AnyView(
                AutoSortPlanView(coordinator: fixture.coordinator)
                    .environmentObject(fixture.store)
            )),
            ("07-voice-assistant", AnyView(
                VoiceAssistantView()
                    .environmentObject(fixture.store)
                    .environment(\.scenePhase, .inactive)
            )),
        ]

        var writtenFiles: [URL] = []
        for (name, view) in screens {
            for (suffix, scheme) in [("light", ColorScheme.light), ("dark", ColorScheme.dark)] {
                let png = try await renderPNG(view: view, colorScheme: scheme)
                XCTAssertGreaterThan(png.count, 1024, "La capture \(name)-\(suffix) est vide ou trop petite.")
                let fileURL = outputDir.appendingPathComponent("\(name)-\(suffix).png")
                try png.write(to: fileURL, options: .atomic)
                writtenFiles.append(fileURL)

                let attachment = XCTAttachment(data: png, uniformTypeIdentifier: "public.png")
                attachment.name = "\(name)-\(suffix).png"
                attachment.lifetime = .keepAlways
                add(attachment)
            }
        }

        XCTAssertEqual(writtenFiles.count, screens.count * 2)
    }

    private func screenshotOutputDirectory() throws -> URL {
        let base: URL
        if let configured = ProcessInfo.processInfo.environment["EUDES_SCREENSHOT_DIR"],
           !configured.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            base = URL(fileURLWithPath: configured, isDirectory: true)
        } else {
            base = FileManager.default.temporaryDirectory
                .appendingPathComponent("eudes-screenshots", isDirectory: true)
        }
        try FileManager.default.createDirectory(at: base, withIntermediateDirectories: true)
        return base
    }

    private func makeFixture() throws -> Fixture {
        let baseDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("EudesScreenshots-" + UUID().uuidString, isDirectory: true)
        let populatedDir = baseDir.appendingPathComponent("populated", isDirectory: true)
        let emptyDir = baseDir.appendingPathComponent("empty", isDirectory: true)
        try FileManager.default.createDirectory(at: populatedDir, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: emptyDir, withIntermediateDirectories: true)

        let suiteName = "EudesScreenshotTests." + UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suiteName))
        defaults.set(true, forKey: "conversationMenuIntroductionV1Completed")
        defaults.set(true, forKey: "keyboardIntroductionV1Seen")
        defaults.set(true, forKey: "recentConversationsExpanded")

        let serverID = UUID(uuidString: "00000000-0000-4000-8000-000000000001")!
        let folderWorkID = UUID(uuidString: "00000000-0000-4000-8000-000000000010")!
        let folderTravelID = UUID(uuidString: "00000000-0000-4000-8000-000000000011")!
        let convActiveID = UUID(uuidString: "00000000-0000-4000-8000-000000000020")!
        let convArchivedID = UUID(uuidString: "00000000-0000-4000-8000-000000000021")!
        let convUnfiledID = UUID(uuidString: "00000000-0000-4000-8000-000000000022")!

        let server = ServerProfile(
            id: serverID,
            name: "Serveur local",
            baseURL: "http://192.168.1.20:8000/v1",
            model: "qwen2.5:14b",
            allowsHTTP: true,
            availableModels: ["qwen2.5:14b", "llama3.2:3b"]
        )

        let activeConversation = Conversation(
            id: convActiveID,
            title: "Plan de randonnée en Bretagne",
            serverID: serverID,
            model: server.model,
            messages: [
                ChatMessage(
                    id: UUID(uuidString: "00000000-0000-4000-8000-000000000101")!,
                    role: .user,
                    text: "Propose-moi trois étapes faciles pour un week-end sur le sentier des douaniers.",
                    state: .complete,
                    createdAt: Self.fixedDate
                ),
                ChatMessage(
                    id: UUID(uuidString: "00000000-0000-4000-8000-000000000102")!,
                    role: .assistant,
                    text: "Voici trois étapes accessibles sur le GR34 :\n\n1. **Perros-Guirec à Ploumanac'h** (7 km) : granit rose et criques abritées.\n2. **Cap Fréhel au Fort La Latte** (5 km) : falaises et vue dégagée sur la mer.\n3. **Pointe du Grouin à Cancale** (8 km) : sentier côtier bien balisé.",
                    state: .complete,
                    createdAt: Self.fixedDate.addingTimeInterval(15)
                ),
            ],
            updatedAt: Self.fixedDate.addingTimeInterval(15),
            contextSummary: "Idées d'étapes courtes sur le GR34 en Bretagne.",
            folderID: nil
        )

        let workConversation = Conversation(
            id: convArchivedID,
            title: "Synthèse des notes d'architecture",
            serverID: serverID,
            model: server.model,
            messages: [
                ChatMessage(
                    id: UUID(uuidString: "00000000-0000-4000-8000-000000000103")!,
                    role: .user,
                    text: "Résume les trois priorités techniques du trimestre.",
                    state: .complete,
                    createdAt: Self.fixedDate.addingTimeInterval(-3600)
                ),
            ],
            updatedAt: Self.fixedDate.addingTimeInterval(-3600),
            folderID: folderWorkID
        )

        let unfiledConversation = Conversation(
            id: convUnfiledID,
            title: "Recette de pâte à crêpes légère",
            serverID: serverID,
            model: server.model,
            messages: [
                ChatMessage(
                    id: UUID(uuidString: "00000000-0000-4000-8000-000000000104")!,
                    role: .user,
                    text: "Donne-moi les proportions pour une douzaine de crêpes.",
                    state: .complete,
                    createdAt: Self.fixedDate.addingTimeInterval(-7200)
                ),
            ],
            updatedAt: Self.fixedDate.addingTimeInterval(-7200),
            contextSummary: "Proportions pour une pâte à crêpes simple.",
            folderID: nil
        )

        let folders = [
            ConversationFolder(id: folderWorkID, name: "Travail"),
            ConversationFolder(id: folderTravelID, name: "Voyages"),
        ]

        var populatedData = AppData()
        populatedData.servers = [server]
        populatedData.folders = folders
        populatedData.conversations = [activeConversation, workConversation, unfiledConversation]
        populatedData.selectedServerID = serverID
        populatedData.selectedConversationID = convActiveID
        try PrivateStorage(directory: populatedDir).save(populatedData)

        var emptyData = AppData()
        emptyData.servers = [server]
        emptyData.folders = folders
        emptyData.conversations = []
        emptyData.selectedServerID = serverID
        emptyData.selectedConversationID = nil
        try PrivateStorage(directory: emptyDir).save(emptyData)

        let store = makeStore(directory: populatedDir, defaults: defaults)
        let emptyStore = makeStore(directory: emptyDir, defaults: defaults)

        let coordinator = AutoSortCoordinator(store: store, makeClassifier: { nil }, defaults: defaults)
        coordinator.plan = AutoSortPlan(
            folderActions: [
                PlanFolderNode(kind: .create(key: "c1", name: "Cuisine", parentKey: nil), isChecked: true),
                PlanFolderNode(kind: .create(key: "c2", name: "Bretagne", parentKey: folderTravelID.uuidString), isChecked: true),
            ],
            moves: [
                PlanMove(conversationID: convActiveID, folderKey: "c2", isChecked: true),
                PlanMove(conversationID: convUnfiledID, folderKey: "c1", isChecked: true),
            ]
        )

        return Fixture(
            directory: baseDir,
            suiteName: suiteName,
            defaults: defaults,
            server: server,
            store: store,
            emptyStore: emptyStore,
            coordinator: coordinator
        )
    }

    private func makeStore(directory: URL, defaults: UserDefaults) -> AppStore {
        AppStore(
            storageDirectory: directory,
            defaults: defaults,
            appleAvailability: { .available },
            readKey: { _ in "" },
            responseContinuation: NoResponseContinuation(),
            applicationIsActive: { true },
            protectedDataAvailable: { true }
        )
    }

    private func renderPNG(view: AnyView, colorScheme: ColorScheme) async throws -> Data {
        let configured = view
            .environment(\.colorScheme, colorScheme)
            .environment(\.locale, Locale(identifier: "fr_FR"))
            .environment(\.dynamicTypeSize, .large)

        let controller = UIHostingController(rootView: configured)
        let window = UIWindow(frame: CGRect(origin: .zero, size: Self.frameSize))
        window.overrideUserInterfaceStyle = colorScheme == .dark ? .dark : .light
        window.backgroundColor = colorScheme == .dark ? .black : .white
        window.rootViewController = controller
        window.makeKeyAndVisible()
        defer {
            window.isHidden = true
            window.rootViewController = nil
        }

        controller.view.frame = window.bounds
        controller.view.setNeedsLayout()
        controller.view.layoutIfNeeded()
        // Laisse les hooks .onAppear et les listes SwiftUI terminer leur première passe de mise en page.
        try await Task.sleep(nanoseconds: 150_000_000)
        controller.view.layoutIfNeeded()

        let format = UIGraphicsImageRendererFormat()
        format.scale = Self.renderScale
        format.opaque = true
        let renderer = UIGraphicsImageRenderer(bounds: window.bounds, format: format)
        let image = renderer.image { _ in
            window.drawHierarchy(in: window.bounds, afterScreenUpdates: true)
        }
        return try XCTUnwrap(image.pngData(), "Impossible d'encoder la capture en PNG.")
    }
}
