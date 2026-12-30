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
        let ephemeralStore: AppStore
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
        let conversation = try XCTUnwrap(fixture.store.current)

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
            ("08-document-library", AnyView(
                DocumentLibrarySettingsView()
                    .environmentObject(fixture.store)
            )),
            ("09-conversation-export", AnyView(
                ConversationExportView(conversation: conversation, isEphemeral: false)
            )),
            ("10-conversation-export-ephemeral", AnyView(
                ConversationExportView(conversation: conversation, isEphemeral: true)
            )),
            ("11-chat-ephemeral-empty", AnyView(
                ZStack {
                    ThemeBackground()
                    ChatView(showAddServer: .constant(false), showConnection: .constant(false), covered: true)
                }
                .environmentObject(fixture.ephemeralStore)
            )),
        ]

        var writtenFiles: [URL] = []
        for (name, view) in screens {
            for (suffix, scheme) in [("light", ColorScheme.light), ("dark", ColorScheme.dark)] {
                let (image, png) = try await renderPNG(view: view, colorScheme: scheme)
                XCTAssertGreaterThan(png.count, 1024, "La capture \(name)-\(suffix) est vide ou trop petite.")
                XCTAssertTrue(
                    hasVisibleContent(image),
                    "La capture \(name)-\(suffix) est uniforme (écran noir ou vide)."
                )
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

    @MainActor
    func testEphemeralFactRowWrapsFullSavingHintInsideCardWidth() {
        let row = EphemeralFactRow(symbol: "tray.and.arrow.down",
                                   text: EphemeralFactRow.savingHint)
            .frame(width: 300)
        let controller = UIHostingController(rootView: row)
        let size = controller.sizeThatFits(in: CGSize(width: 300, height: CGFloat.greatestFiniteMagnitude))
        XCTAssertEqual(EphemeralFactRow.savingHint, "Enregistrable à tout moment via le menu « … »")
        XCTAssertGreaterThan(size.height, 42, "La phrase complète doit se replier sur plusieurs lignes")
        XCTAssertLessThanOrEqual(size.width, 301)
    }

    @MainActor
    func testMemoryComposerButtonHasNoFactCountBadge() async throws {
        let baseDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("EudesMemoryButton-" + UUID().uuidString, isDirectory: true)
        defer { try? FileManager.default.removeItem(at: baseDir) }
        let suiteName = "EudesMemoryButtonTests." + UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suiteName))
        defer { defaults.removePersistentDomain(forName: suiteName) }
        defaults.set(true, forKey: "memoryLongTermEnabled")
        let emptyDir = baseDir.appendingPathComponent("empty", isDirectory: true)
        let fullDir = baseDir.appendingPathComponent("full", isDirectory: true)
        try FileManager.default.createDirectory(at: emptyDir, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: fullDir, withIntermediateDirectories: true)
        let data = AppData()
        try PrivateStorage(directory: emptyDir).save(data)
        try PrivateStorage(directory: fullDir).save(data)
        try MemoryStorage(directory: emptyDir).save(MemoryState(enabled: true))
        try MemoryStorage(directory: fullDir).save(MemoryState(enabled: true, facts: [
            MemoryFact(text: "Aime le Swift", confidence: 0.9),
            MemoryFact(text: "Aime le jardinage", confidence: 0.9),
            MemoryFact(text: "Travaille sur Eudes", confidence: 0.9)
        ]))
        let emptyStore = makeStore(directory: emptyDir, defaults: defaults, memoryEmbed: { _ in nil })
        let fullStore = makeStore(directory: fullDir, defaults: defaults, memoryEmbed: { _ in nil })
        XCTAssertEqual(emptyStore.memoryFactCount, 0)
        XCTAssertEqual(fullStore.memoryFactCount, 3)

        func button(store: AppStore) -> AnyView {
            AnyView(
                MemoryComposerButton(showMemorySheet: .constant(false))
                    .environmentObject(store)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            )
        }
        let (_, emptyPNG) = try await renderPNG(view: button(store: emptyStore), colorScheme: .light)
        let (_, fullPNG) = try await renderPNG(view: button(store: fullStore), colorScheme: .light)

        XCTAssertEqual(emptyPNG, fullPNG)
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
        let ephemeralDir = baseDir.appendingPathComponent("ephemeral", isDirectory: true)
        try FileManager.default.createDirectory(at: ephemeralDir, withIntermediateDirectories: true)
        try PrivateStorage(directory: ephemeralDir).save(emptyData)

        let library = try DocumentLibraryStore(directory: populatedDir)
        let libraryText = "# Notes fictives\n- À réutiliser"
        let libraryBytes = Data(libraryText.utf8)
        _ = try library.add(
            attachment: DocumentAttachment(name: "notes-exemple.md", kind: .markdown,
                                           sourceBytes: libraryBytes.count, text: libraryText),
            original: DocumentImport.Original(data: libraryBytes, fileExtension: "md"),
            now: Self.fixedDate
        )

        let store = makeStore(directory: populatedDir, defaults: defaults)
        let emptyStore = makeStore(directory: emptyDir, defaults: defaults)
        let ephemeralStore = makeStore(directory: ephemeralDir, defaults: defaults)
        ephemeralStore.startEphemeralConversation()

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
            ephemeralStore: ephemeralStore,
            coordinator: coordinator
        )
    }

    private func makeStore(directory: URL, defaults: UserDefaults,
                           memoryEmbed: @escaping (String) -> [Double]? = MemoryService.embed) -> AppStore {
        AppStore(
            storageDirectory: directory,
            defaults: defaults,
            appleAvailability: { .available },
            memoryEmbed: memoryEmbed,
            readKey: { _ in "" },
            responseContinuation: NoResponseContinuation(),
            applicationIsActive: { true },
            protectedDataAvailable: { true }
        )
    }

    private func renderPNG(view: AnyView, colorScheme: ColorScheme) async throws -> (UIImage, Data) {
        let configured = view
            .environment(\.colorScheme, colorScheme)
            .environment(\.locale, Locale(identifier: "fr_FR"))
            .environment(\.dynamicTypeSize, .large)

        let controller = UIHostingController(rootView: configured)
        let scenes = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
        let windowScene = scenes.first(where: { $0.activationState == .foregroundActive }) ?? scenes.first

        let window: UIWindow
        if let windowScene {
            window = UIWindow(windowScene: windowScene)
        } else {
            window = UIWindow(frame: CGRect(origin: .zero, size: Self.frameSize))
        }
        window.frame = CGRect(origin: .zero, size: Self.frameSize)
        window.windowLevel = .alert + 1
        window.overrideUserInterfaceStyle = colorScheme == .dark ? .dark : .light
        window.backgroundColor = colorScheme == .dark ? .black : .white
        window.rootViewController = controller
        window.makeKeyAndVisible()
        defer {
            window.isHidden = true
            window.rootViewController = nil
        }

        controller.view.frame = window.bounds
        window.layoutIfNeeded()
        controller.view.setNeedsLayout()
        controller.view.layoutIfNeeded()
        // Laisse les hooks .onAppear et les listes SwiftUI terminer leur première passe de mise en page.
        try await Task.sleep(nanoseconds: 250_000_000)
        CATransaction.flush()
        controller.view.layoutIfNeeded()

        let format = UIGraphicsImageRendererFormat()
        format.scale = Self.renderScale
        format.opaque = true
        let renderer = UIGraphicsImageRenderer(bounds: window.bounds, format: format)
        let image = renderer.image { context in
            if !window.drawHierarchy(in: window.bounds, afterScreenUpdates: true) {
                window.layer.render(in: context.cgContext)
            }
        }
        let png = try XCTUnwrap(image.pngData(), "Impossible d'encoder la capture en PNG.")
        return (image, png)
    }

    private func hasVisibleContent(_ image: UIImage) -> Bool {
        guard let cgImage = image.cgImage else { return false }
        let width = 32
        let height = 32
        var pixels = [UInt8](repeating: 0, count: width * height * 4)
        let colorSpace = CGColorSpaceCreateDeviceRGB()
        let bitmapInfo = CGImageAlphaInfo.premultipliedLast.rawValue
        return pixels.withUnsafeMutableBytes { buffer in
            guard let baseAddress = buffer.baseAddress,
                  let context = CGContext(
                      data: baseAddress,
                      width: width,
                      height: height,
                      bitsPerComponent: 8,
                      bytesPerRow: width * 4,
                      space: colorSpace,
                      bitmapInfo: bitmapInfo
                  ) else {
                return false
            }
            context.draw(cgImage, in: CGRect(x: 0, y: 0, width: width, height: height))

            let first = (buffer[0], buffer[1], buffer[2])
            for index in stride(from: 4, to: buffer.count, by: 4) {
                if abs(Int(buffer[index]) - Int(first.0)) > 4
                    || abs(Int(buffer[index + 1]) - Int(first.1)) > 4
                    || abs(Int(buffer[index + 2]) - Int(first.2)) > 4 {
                    return true
                }
            }
            return false
        }
    }
}
