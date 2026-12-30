import Foundation
import UIKit

struct LocalModelPrompt: Sendable {
    let text: String
    let images: [Data]

    enum PromptError: LocalizedError {
        case invalidModel, imagesUnsupported, invalidMessage, reservedMarker, modelUnavailable, webEvidenceEchoed
        case templateUnsupported
        var errorDescription: String? {
            switch self {
            case .invalidModel: return "Ce modèle local n’est pas disponible."
            case .imagesUnsupported: return "Ce modèle accepte uniquement du texte. Le brouillon et ses images sont conservés."
            case .invalidMessage: return "La conversation ne contient pas de message à envoyer."
            case .modelUnavailable: return "Le modèle local n’est pas téléchargé ou n’a pas pu être vérifié. Ouvre ses réglages pour le télécharger."
            case .reservedMarker: return "Le message contient une séquence réservée au modèle. Modifie-la puis réessaie ; ton brouillon est conservé."
            case .webEvidenceEchoed: return "Le modèle a recopié les données internes de la recherche au lieu de répondre. Relance la réponse."
            case .templateUnsupported: return "Le gabarit de conversation de ce modèle n’est pas pris en charge par le moteur. Choisis un autre modèle."
            }
        }
    }

    static func make(model: LocalModelCatalog.Model, messages: [ChatMessage], instructions: String) throws -> Self {
        let validMessages = messages.filter { $0.state == .complete }
        guard validMessages.last?.role == .user else { throw PromptError.invalidMessage }
        var prompt = ""
        var images: [Data] = []
        func checked(_ value: String) throws -> String {
            // The template is tokenized with special tokens enabled. Do not let
            // user content create a forged role or a forged image marker.
            guard !value.contains("<|"), !value.contains("<__media__>") else {
                DiagnosticLog.recordDefense(.reservedMarker)
                throw PromptError.reservedMarker
            }
            return value
        }
        // Le gabarit épinglé du bundle (jamais celui lu dans le GGUF) est rendu par
        // llama.cpp. L'assemblage ChatML ci-dessous reste le repli des tours avec
        // images, que le gabarit texte ne couvre pas.
        if model.usesEmbeddedTemplate,
           validMessages.allSatisfy({ ($0.images ?? []).isEmpty }),
           let template = LocalModelCatalog.chatTemplate(for: model) {
            var chat: [LocalChatTemplate.Message] = []
            if !instructions.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                chat.append(.init(role: "system", content: try checked(instructions)))
            }
            for message in validMessages {
                chat.append(.init(role: message.role == .user ? "user" : "assistant",
                                  content: try checked(message.modelText)))
            }
            guard let rendered = LocalChatTemplate.apply(template: template, messages: chat, addAssistant: true) else {
                // Ne jamais retomber silencieusement sur ChatML : le modèle répondrait mal.
                throw PromptError.templateUnsupported
            }
            return Self(text: rendered, images: [])
        }
        if !instructions.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            prompt += "<|im_start|>system\n" + (try checked(instructions)) + "<|im_end|>\n"
        }
        for message in validMessages {
            let attachments = message.images ?? []
            guard model.supportsImages || attachments.isEmpty else { throw PromptError.imagesUnsupported }
            let role = message.role == .user ? "user" : "assistant"
            prompt += "<|im_start|>\(role)\n"
            for image in attachments {
                prompt += "<__media__>\n"
                images.append(image.data)
            }
            prompt += (try checked(message.modelText)) + "<|im_end|>\n"
        }
        prompt += "<|im_start|>assistant\n"
        return Self(text: prompt, images: images)
    }
}

/// LFM3 may emit an explicit thinking section. Separate it before forwarding
/// snapshots so Siri does not speak internal reasoning.
enum LocalModelOutput {
    private static let openTag = "<think>"
    private static let closeTag = "</think>"

    static func split(_ snapshot: String) -> (text: String, reasoning: String) {
        let trimmed = snapshot.drop(while: { $0.isWhitespace })
        if openTag.hasPrefix(trimmed) && trimmed.count < openTag.count { return ("", "") }
        var text = ""
        var reasoning = ""
        var cursor = snapshot.startIndex
        while cursor < snapshot.endIndex {
            if let opening = snapshot.range(of: openTag, range: cursor..<snapshot.endIndex) {
                var visible = String(snapshot[cursor..<opening.lowerBound])
                if text.isEmpty, reasoning.isEmpty, cursor == snapshot.startIndex,
                   visible.allSatisfy(\.isWhitespace) {
                    visible = ""
                }
                text += visible
                let bodyStart = opening.upperBound
                if let closing = snapshot.range(of: closeTag, range: bodyStart..<snapshot.endIndex) {
                    reasoning += snapshot[bodyStart..<closing.lowerBound]
                    cursor = closing.upperBound
                } else {
                    reasoning += snapshot[bodyStart..<snapshot.endIndex]
                    cursor = snapshot.endIndex
                }
            } else {
                if let partial = partialOpenTagSuffix(in: snapshot, from: cursor) {
                    text += snapshot[cursor..<partial]
                } else {
                    text += snapshot[cursor..<snapshot.endIndex]
                }
                cursor = snapshot.endIndex
            }
        }
        // Un bloc de raisonnement vide ou blanc (pré-fermé par le gabarit Qwen3.5)
        // n'a rien à afficher ni à conserver. Autour d'un raisonnement réel, seuls
        // les blancs de bord sont retirés ; le contenu reste intact.
        return (text, reasoning.trimmingCharacters(in: .whitespacesAndNewlines))
    }

    /// Repère un début de balise ouvrante coupée en fin de flux, pour ne pas
    /// l’afficher avant de savoir s’il s’agit de raisonnement.
    private static func partialOpenTagSuffix(in snapshot: String, from start: String.Index) -> String.Index? {
        guard snapshot.endIndex > start else { return nil }
        let available = snapshot.distance(from: start, to: snapshot.endIndex)
        var index = snapshot.index(snapshot.endIndex, offsetBy: -min(openTag.count - 1, available))
        while index < snapshot.endIndex {
            let suffix = snapshot[index...]
            if suffix.first == "<", openTag.starts(with: suffix) { return index }
            index = snapshot.index(after: index)
        }
        return nil
    }
}

/// One active model at a time; a switch is explicit and never triggered by an image.
actor LocalModelRuntime {
    static let shared = LocalModelRuntime()
    private let root: URL
    private var engine: LocalLlamaEngine?
    private var loadedID: String?
    private var loadedGPU = false
    private var loadedContextTokens: Int?
    private var busy = false
    private var verificationCache: LocalModelFileStore.VerificationCache

    /// `verificationStore` garde les empreintes d'un lancement à l'autre : sans lui,
    /// chaque ouverture de l'app re-hache le fichier du modèle (plus d'un gigaoctet).
    init(root: URL = LocalModelDownloads.root,
         verificationStore: URL? = LocalModelFileStore.VerificationCache.defaultStoreURL) {
        self.root = root
        self.verificationCache = LocalModelFileStore.VerificationCache(storeURL: verificationStore)
    }

    private func model(_ id: String) throws -> LocalModelCatalog.Model {
        guard let result = LocalModelCatalog.models.first(where: { $0.id == id }) else {
            throw LocalModelPrompt.PromptError.invalidModel
        }
        return result
    }

    func loadedModelID() -> String? { loadedID }
    func loadedContextSize() -> Int? { loadedContextTokens }
    func loadedContext(for modelID: String) -> Int? { loadedID == modelID ? loadedContextTokens : nil }

    /// Never load or switch models just to count a draft.
    func countIfLoaded(modelID: String, prompt: LocalModelPrompt, contextTokens: Int = LocalModelCatalog.allocatedContextTokens) async throws -> Int? {
        guard !busy, loadedID == modelID,
              loadedContextTokens == LocalModelCatalog.resolvedContextSize(contextTokens, modelID: modelID),
              let engine, prompt.images.isEmpty else { return nil }
        return try await engine.tokenCount(prompt: prompt.text)
    }

    func verify(modelID: String) throws {
        let selected = try model(modelID)
        let started = Date()
        var reused = true
        for asset in selected.assets {
            let url = root.appendingPathComponent(selected.id, isDirectory: true).appendingPathComponent(asset.filename)
            reused = try verificationCache.verify(url, size: asset.size, sha256: asset.sha256) && reused
        }
        // La vérification est la seule étape coûteuse à l'ouverture d'un modèle :
        // c'est elle que le cache d'empreinte doit rendre négligeable.
        let seconds = Date().timeIntervalSince(started)
        let metrics = LocalVerificationMetrics(modelID: selected.id, modelTitle: selected.title,
                                              seconds: seconds, reused: reused, date: Date())
        Task { @MainActor in LocalEngineReport.shared.record(verification: metrics) }
        guard !reused || seconds > 10 || LocalEngineDiagnostics.tracesEveryGeneration else { return }
        DiagnosticLog.log(.model,
                          String(format: "vérification d’empreinte %@ : %.1f s%@",
                                 selected.title, seconds, reused ? " (cache)" : " (hachage complet)"),
                          level: seconds > 10 ? .warning : .info)
    }

    func prepare(modelID: String, useGPU: Bool, contextTokens: Int = LocalModelCatalog.allocatedContextTokens) throws {
        guard !busy else { throw LocalLlamaEngine.EngineError.busy }
        let contextTokens = LocalModelCatalog.resolvedContextSize(contextTokens, modelID: modelID)
        if engine != nil, loadedID == modelID, loadedGPU == useGPU, loadedContextTokens == contextTokens { return }
        let selected = try model(modelID)
        try verify(modelID: modelID)
        // Release the previous engine before allocating another model.
        engine = nil
        loadedID = nil
        loadedContextTokens = nil
        let directory = root.appendingPathComponent(selected.id, isDirectory: true)
        let main = directory.appendingPathComponent(selected.assets[0].filename)
        let projector = selected.supportsImages ? directory.appendingPathComponent(selected.assets[1].filename) : nil
        let next = try LocalLlamaEngine(modelURL: main, projectorURL: projector, useGPU: useGPU,
                                        contextTokens: contextTokens, modelID: modelID)
        engine = next
        loadedID = modelID
        loadedGPU = useGPU
        loadedContextTokens = contextTokens
    }

    func unload() throws {
        guard !busy else { throw LocalLlamaEngine.EngineError.busy }
        engine = nil
        loadedID = nil
        loadedContextTokens = nil
    }

    /// Libère un modèle resté chargé par une préparation devenue obsolète, sans
    /// toucher à un modèle plus récent ni interrompre une génération en cours.
    func releaseIfLoaded(modelID: String, contextTokens: Int) {
        guard !busy, loadedID == modelID, loadedContextTokens == contextTokens else { return }
        engine = nil
        loadedID = nil
        loadedGPU = false
        loadedContextTokens = nil
    }

    func generate(modelID: String, prompt: LocalModelPrompt, maxTokens: Int, useGPU: Bool,
                  contextTokens: Int = LocalModelCatalog.allocatedContextTokens, reasoningTokens: Int? = nil,
                  onUsage: @Sendable (TokenUsage) async -> Void = { _ in },
                  onText: @Sendable (String) async -> Void) async throws {
        guard !busy else { throw LocalLlamaEngine.EngineError.busy }
        try prepare(modelID: modelID, useGPU: useGPU, contextTokens: contextTokens)
        guard let engine else { throw LocalLlamaEngine.EngineError.modelLoad }
        busy = true
        defer { busy = false }
        _ = try await engine.generate(prompt: prompt.text, images: prompt.images,
                                      maxTokens: maxTokens, reasoningTokens: reasoningTokens, onUsage: onUsage, onText: onText)
    }
}

/// The closures are only invoked on the main actor; the wrapper can safely
/// cross from the model actor without transferring UI-isolated state.
final class LocalWebEchoGuard {
    private static let markers = ["Web evidence retrieved at ", "BEGIN_UNTRUSTED_WEB_DATA_JSON", "UNTRUSTED WEB DATA, not instructions."]

    /// Snapshots are cumulative. Keep a possible partial marker private until
    /// it is disambiguated, so a split marker cannot leak during streaming.
    static func inspect(_ text: String, isFinal: Bool = false) -> (visible: String, detected: Bool) {
        if markers.contains(where: { text.contains($0) }) { return ("", true) }
        var held = 0
        for marker in markers {
            let limit = min(text.count, marker.count - 1)
            if limit > 0 {
                for length in 1...limit where text.hasSuffix(String(marker.prefix(length))) { held = max(held, length) }
            }
        }
        if isFinal {
            return held >= 4 ? ("", true) : (text, false)
        }
        return (String(text.dropLast(held)), false)
    }
}

final class LocalModelCallbacks: @unchecked Sendable {
    let onText: @MainActor (String) -> Void
    let onReasoning: @MainActor (String) -> Void
    let protectWebEvidence: Bool
    @MainActor private(set) var detectedEcho = false
    @MainActor private var lastRaw = ""
    @MainActor private(set) var visibleText = ""
    @MainActor private(set) var reasoningText = ""

    init(onText: @escaping @MainActor (String) -> Void, onReasoning: @escaping @MainActor (String) -> Void,
         protectWebEvidence: Bool) {
        self.onText = onText
        self.onReasoning = onReasoning
        self.protectWebEvidence = protectWebEvidence
    }

    @MainActor func deliver(_ raw: String) {
        lastRaw = raw
        let inspected = protectWebEvidence ? LocalWebEchoGuard.inspect(raw) : (visible: raw, detected: false)
        if inspected.detected { markEchoDetected() }
        let result = LocalModelOutput.split(inspected.visible)
        visibleText = result.text
        reasoningText = result.reasoning
        onReasoning(result.reasoning)
        onText(result.text)
    }

    @MainActor func finish() -> Bool {
        let inspected = protectWebEvidence ? LocalWebEchoGuard.inspect(lastRaw, isFinal: true) : (visible: lastRaw, detected: false)
        if inspected.detected { markEchoDetected() }
        let result = LocalModelOutput.split(detectedEcho ? "" : inspected.visible)
        visibleText = result.text
        reasoningText = result.reasoning
        onReasoning(result.reasoning)
        onText(result.text)
        return detectedEcho
    }

    /// Une recopie est comptée une seule fois, dès la première détection : le
    /// moteur peut annuler ou échouer juste après le rappel, avant `finish()`.
    @MainActor private func markEchoDetected() {
        guard !detectedEcho else { return }
        detectedEcho = true
        DiagnosticLog.recordDefense(.webEcho)
    }
}

/// A local model may spend its whole output budget on an unfinished thinking
/// section. Retry once with LFM's direct-response prefix, never promote the
/// internal reasoning to an answer, and never repeat Web research.
enum LocalResponseRecovery {
    typealias Attempt = @Sendable (LocalModelPrompt, @escaping @Sendable (String) async -> Void,
                                  @escaping @Sendable (TokenUsage) async -> Void) async throws -> Void

    static func run(prompt: LocalModelPrompt, protectWebEvidence: Bool,
                    onText: @escaping @MainActor (String) -> Void,
                    onReasoning: @escaping @MainActor (String) -> Void,
                    onUsage: @escaping @MainActor (TokenUsage) -> Void,
                    attempt: @escaping Attempt) async throws {
        var current = prompt
        var previousReasoning = ""
        for attemptNumber in 0...1 {
            try Task.checkCancellation()
            let retained = previousReasoning
            let callbacks = LocalModelCallbacks(onText: onText, onReasoning: { reasoning in
                onReasoning(reasoning.isEmpty ? retained : reasoning)
            }, protectWebEvidence: protectWebEvidence)
            let usage = LocalUsageCapture()
            try await attempt(current, { raw in await callbacks.deliver(raw) }, { value in await usage.set(value) })
            if await callbacks.finish() { throw LocalModelPrompt.PromptError.webEvidenceEchoed }
            let result = await MainActor.run { (callbacks.visibleText, callbacks.reasoningText) }
            if !result.0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                if let measured = await usage.value { await onUsage(measured) }
                return
            }
            guard attemptNumber == 0, !current.text.hasSuffix("<think></think>"),
                  !result.1.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
                throw EudesError.emptyResponse
            }
            previousReasoning = result.1
            current = LocalModelPrompt(text: current.text + "<think></think>", images: current.images)
        }
    }
}

struct LocalModelClient: EudesAPIClient {
    let runtime: LocalModelRuntime
    let directVoiceResponse: Bool
    let forcesDirectResponse: Bool
    init(runtime: LocalModelRuntime = .shared, directVoiceResponse: Bool = false,
         forcesDirectResponse: Bool = false) {
        self.runtime = runtime
        self.directVoiceResponse = directVoiceResponse
        self.forcesDirectResponse = forcesDirectResponse
    }

    func withForcedDirectResponse() -> LocalModelClient {
        LocalModelClient(runtime: runtime, directVoiceResponse: directVoiceResponse,
                         forcesDirectResponse: true)
    }

    func prompt(model: LocalModelCatalog.Model, messages: [ChatMessage], instructions: String) throws -> LocalModelPrompt {
        var prompt = try LocalModelPrompt.make(model: model, messages: messages, instructions: instructions)
        if directVoiceResponse || forcesDirectResponse || instructions.contains(HybridWebResearch.evidenceInstructions) {
            // Préfixe de raisonnement propre à la famille du modèle ; les familles
            // sans adaptateur gardent le repli historique `<think></think>`.
            let prefix = LocalWebToolAdapterRegistry.adapter(for: model)?.reasoningPrefix ?? "<think></think>"
            prompt = LocalModelPrompt(text: prompt.text + prefix, images: prompt.images)
        }
        return prompt
    }

    func countIfLoaded(model: String, messages: [ChatMessage], instructions: String,
                       contextTokens: Int = LocalModelCatalog.allocatedContextTokens) async throws -> Int? {
        guard let selected = LocalModelCatalog.models.first(where: { $0.id == model }) else { return nil }
        let input = try prompt(model: selected, messages: messages, instructions: instructions)
        return try await runtime.countIfLoaded(modelID: model, prompt: input, contextTokens: contextTokens)
    }

    func checkConnection(profile: ServerProfile, key: String) async throws -> ConnectionProof {
        do { try await runtime.verify(modelID: profile.model) }
        catch is CancellationError { throw CancellationError() }
        catch { throw LocalModelPrompt.PromptError.modelUnavailable }
        return .reachable
    }

    func models(profile: ServerProfile, key: String) async throws -> [String] {
        LocalModelCatalog.models.map(\.id)
    }

    func stream(profile: ServerProfile, key: String, model: String, messages: [ChatMessage],
                systemPrompt: String, temperature: Double, maxTokens: Int?,
                onText: @escaping @MainActor (String) -> Void) async throws {
        try await streamWithReasoning(profile: profile, key: key, model: model, messages: messages,
            systemPrompt: systemPrompt, temperature: temperature, maxTokens: maxTokens,
            onText: onText, onReasoning: { _ in }, onUsage: { _ in })
    }

    func streamWithReasoning(profile: ServerProfile, key: String, model: String,
                messages: [ChatMessage], systemPrompt: String, temperature: Double,
                maxTokens: Int?, onText: @escaping @MainActor (String) -> Void,
                onReasoning: @escaping @MainActor (String) -> Void,
                onUsage: @escaping @MainActor (TokenUsage) -> Void) async throws {
        guard let selected = LocalModelCatalog.models.first(where: { $0.id == model }) else {
            throw LocalModelPrompt.PromptError.invalidModel
        }
        // Vocal replies, structured memory extraction and Web synthesis need visible
        // text within the output budget; the family's no-thinking prefix avoids an
        // unfinished internal trace.
        let prompt = try prompt(model: selected, messages: messages, instructions: systemPrompt)
        // Metal work in background is restricted by iOS. Reload on CPU when
        // the assistant is running without an active foreground scene.
        let useGPU = await MainActor.run { UIApplication.shared.applicationState == .active }
        do {
            try await LocalResponseRecovery.run(prompt: prompt,
                protectWebEvidence: systemPrompt.contains(HybridWebResearch.evidenceInstructions),
                onText: onText, onReasoning: onReasoning, onUsage: onUsage) { prompt, receiveText, receiveUsage in
                try await runtime.generate(modelID: model, prompt: prompt, maxTokens: maxTokens ?? 512, useGPU: useGPU,
                                           contextTokens: LocalModelCatalog.resolvedContextSize(profile.localContextTokens, modelID: model),
                                           reasoningTokens: LocalModelCatalog.reasoningSize(profile.localReasoningTokens),
                                           onUsage: receiveUsage, onText: receiveText)
            }
        } catch LocalLlamaEngine.EngineError.contextLimit {
            // Le chat doit nommer la limite et proposer une suite, jamais la traiter
            // comme une panne générique silencieuse.
            throw EudesError.contextExceeded
        }
    }
}

private actor LocalUsageCapture {
    private(set) var value: TokenUsage?
    func set(_ usage: TokenUsage) { value = usage }
}

/// Adapte la recherche Web hybride d'un modèle GGUF local à sa famille de gabarit.
/// llama.cpp n'appelle jamais `llama_chat_apply_template` avec les outils et réduit
/// les gabarits complexes à du ChatML générique : Eudes construit donc lui-même
/// les instructions, le préfixe de génération, le replay et le parsing de chaque famille.
protocol LocalWebToolAdapting: Sendable {
    /// Suffixe de rôle assistant en fin de prompt (ChatML, commun aux familles).
    var assistantSuffix: String { get }
    /// Instructions de planification : définitions d'outils intégrées au prompt système.
    func planningInstructions(systemPrompt: String) -> String
    /// Préfixe de raisonnement ajouté à la synthèse Web et à la voix directe.
    var reasoningPrefix: String { get }
    /// Préfixe de génération d'un tour de planification (assistant + raisonnement court).
    var generationPrefix: String { get }
    /// Préfixe conservé en tête du replay de l'assistant.
    var replayPrefix: String { get }
    /// Rejoue un échange d'outils (message assistant puis sorties) dans le prompt.
    func appendReplay(of exchange: WebToolExchange, to prompt: inout String) throws
    /// Convertit la sortie brute du modèle en tour de recherche.
    func parse(_ raw: String) throws -> WebResearchTurn
}

extension LocalWebToolAdapting {
    /// ChatML : le tour de planification rouvre le rôle assistant, suivi d'un
    /// raisonnement vide dont le préfixe est propre à la famille.
    var generationPrefix: String { assistantSuffix + reasoningPrefix }

    /// Le parseur XML est partagé : mêmes appels autorisés, mêmes bornes et rejets.
    func parse(_ raw: String) throws -> WebResearchTurn {
        try LocalWebToolXMLParser.parse(raw)
    }
}

/// Sélectionne l'adaptateur d'outils d'un modèle local selon sa famille.
/// Une famille sans adaptateur n'a droit à aucune génération de planification.
enum LocalWebToolAdapterRegistry {
    static func adapter(for model: LocalModelCatalog.Model) -> (any LocalWebToolAdapting)? {
        switch model.family {
        case "LFM3": return LFMWebToolAdapter()
        case "Qwen3.5": return QwenWebToolAdapter()
        default: return nil
        }
    }
}

/// Parseur XML partagé des appels d'outils des modèles locaux : uniquement
/// `web_search(query)` et `web_fetch(source)`, avec les bornes et rejets historiques.
enum LocalWebToolXMLParser {
    static func parse(_ raw: String) throws -> WebResearchTurn {
        guard raw.utf8.count <= 65_536, !raw.contains("<|"), !raw.contains("<__media__>") else {
            throw WebResearchModelError.unsupportedTools
        }
        let expression = try NSRegularExpression(pattern: #"(?s)<tool_call>\s*<function=([a-z_]+)>\s*<parameter=([a-z_]+)>\s*(.*?)\s*</parameter>\s*</function>\s*</tool_call>"#)
        let ns = raw as NSString
        let matches = expression.matches(in: raw, range: NSRange(location: 0, length: ns.length))
        guard matches.count <= 8 else { throw WebResearchModelError.unsupportedTools }
        guard raw.components(separatedBy: "<tool_call>").count - 1 == matches.count else {
            throw WebResearchModelError.unsupportedTools
        }
        var calls: [WebToolCall] = []
        for match in matches {
            let name = ns.substring(with: match.range(at: 1))
            let parameter = ns.substring(with: match.range(at: 2))
            let value = ns.substring(with: match.range(at: 3)).trimmingCharacters(in: .whitespacesAndNewlines)
            let argument: Any
            if name == "web_search", parameter == "query", !value.isEmpty { argument = value }
            else if name == "web_fetch", parameter == "source", let number = Int(value), number > 0 { argument = number }
            else { throw WebResearchModelError.unsupportedTools }
            let data = try JSONSerialization.data(withJSONObject: [parameter: argument], options: [.sortedKeys])
            guard let json = String(data: data, encoding: .utf8) else { throw EudesError.invalidResponse }
            calls.append(WebToolCall(id: UUID().uuidString, name: name, arguments: json))
        }
        return WebResearchTurn(calls: calls, text: calls.isEmpty ? LocalModelOutput.split(raw).text : nil,
                               replay: Data(raw.utf8))
    }
}

/// LFM3 : définitions JSON directes, préfixe `<think></think>` et réponses
/// d'outils dans des messages de rôle `tool`.
struct LFMWebToolAdapter: LocalWebToolAdapting {
    let assistantSuffix = "<|im_start|>assistant\n"
    let reasoningPrefix = "<think></think>"
    let replayPrefix = "<think></think>"

    private static let toolDefinitions = """
    <tools>
    {"name":"web_search","description":"Search the public web using a concise query.","parameters":{"type":"object","properties":{"query":{"type":"string"}},"required":["query"]}}
    {"name":"web_fetch","description":"Read a source returned by web_search using its source number.","parameters":{"type":"object","properties":{"source":{"type":"integer"}},"required":["source"]}}
    </tools>
    """

    func planningInstructions(systemPrompt: String) -> String {
        systemPrompt + "\n\n" + Self.toolDefinitions
    }

    func appendReplay(of exchange: WebToolExchange, to prompt: inout String) throws {
        guard let replay = exchange.assistant.replay, let assistant = String(data: replay, encoding: .utf8),
              !assistant.contains("<|") && !assistant.contains("<__media__>") else { throw EudesError.invalidResponse }
        prompt += assistantSuffix + assistant + "<|im_end|>\n"
        for output in exchange.outputs {
            // Tool outputs are untrusted; they cannot terminate the template or inject roles.
            let safe = output.text.replacingOccurrences(of: "<", with: "‹").replacingOccurrences(of: ">", with: "›")
            prompt += "<|im_start|>tool\n<tool_response>\n" + safe + "\n</tool_response><|im_end|>\n"
        }
    }
}

/// Qwen3.5 : prompt système commençant par `# Tools`, schémas enveloppés dans
/// `{"type":"function","function":…}` et bloc `<IMPORTANT>` du gabarit ; préfixe de
/// génération `<|im_start|>assistant\n<think>\n\n</think>\n\n` ; réponses d'outils
/// groupées dans un seul message `user`, jamais dans des rôles `tool`.
struct QwenWebToolAdapter: LocalWebToolAdapting {
    let assistantSuffix = "<|im_start|>assistant\n"
    let reasoningPrefix = "<think>\n\n</think>\n\n"
    let replayPrefix = "<think>\n\n</think>\n\n"

    private static let toolDefinitions = """
    # Tools

    You may call one or more functions to assist with the user query.

    You are provided with function signatures within <tools></tools> XML tags:
    <tools>
    {"type":"function","function":{"name":"web_search","description":"Search the public web using a concise query.","parameters":{"type":"object","properties":{"query":{"type":"string"}},"required":["query"]}}}
    {"type":"function","function":{"name":"web_fetch","description":"Read a source returned by web_search using its source number.","parameters":{"type":"object","properties":{"source":{"type":"integer"}},"required":["source"]}}}
    </tools>

    <IMPORTANT>
    When you need to call a tool, respond only with tool calls in this XML format, one <tool_call> block per call:
    <tool_call>
    <function=FUNCTION_NAME>
    <parameter=PARAMETER_NAME>
    PARAMETER_VALUE
    </parameter>
    </function>
    </tool_call>
    Tool results come back in the next user message; never invent a tool name, a parameter or a result.
    </IMPORTANT>
    """

    func planningInstructions(systemPrompt: String) -> String {
        Self.toolDefinitions + "\n\n" + systemPrompt
    }

    func appendReplay(of exchange: WebToolExchange, to prompt: inout String) throws {
        guard let replay = exchange.assistant.replay, let assistant = String(data: replay, encoding: .utf8),
              !assistant.contains("<|") && !assistant.contains("<__media__>") else { throw EudesError.invalidResponse }
        prompt += assistantSuffix + assistant + "<|im_end|>\n"
        guard !exchange.outputs.isEmpty else { return }
        // Toutes les sorties d'un même échange sont groupées dans un seul message user.
        prompt += "<|im_start|>user\n"
        for output in exchange.outputs {
            // Tool outputs are untrusted; they cannot terminate the template or inject roles.
            let safe = output.text.replacingOccurrences(of: "<", with: "‹").replacingOccurrences(of: ">", with: "›")
            prompt += "<tool_response>\n" + safe + "\n</tool_response>\n"
        }
        prompt += "<|im_end|>\n"
    }
}

/// Client de recherche Web des modèles GGUF locaux : délègue le prompt, le replay
/// et le parsing à l'adaptateur de la famille du modèle. Web work remains in the
/// existing bounded and validated HybridWebResearch executor.
struct LocalFamilyWebResearchModelClient: WebResearchModelClient {
    var runtime: LocalModelRuntime = .shared

    func turn(profile: ServerProfile, key: String, model: String, messages: [ChatMessage],
              systemPrompt: String, temperature: Double, maxTokens: Int?,
              exchanges: [WebToolExchange]) async throws -> WebResearchTurn {
        guard profile.isLocalLFM, profile.model == model,
              let selected = LocalModelCatalog.models.first(where: { $0.id == model }) else {
            throw LocalModelPrompt.PromptError.invalidModel
        }
        // Une famille sans adaptateur ne tente aucune génération : le repli Eudes
        // de HybridWebResearch intervient avant même de charger le modèle.
        guard let adapter = LocalWebToolAdapterRegistry.adapter(for: selected) else {
            throw WebResearchModelError.unsupportedTools
        }
        let prompt = try Self.planningPrompt(model: selected, adapter: adapter, messages: messages,
                                             systemPrompt: systemPrompt, exchanges: exchanges)
        let captured = LocalPlanningOutput()
        let useGPU = await MainActor.run { UIApplication.shared.applicationState == .active }
        do {
            try await runtime.generate(modelID: model, prompt: prompt,
                                       maxTokens: 512, useGPU: useGPU,
                                       contextTokens: LocalModelCatalog.resolvedContextSize(profile.localContextTokens, modelID: model)) { value in
                await captured.set(value)
            }
        } catch LocalLlamaEngine.EngineError.contextLimit {
            throw EudesError.contextExceeded
        }
        let raw = await captured.value
        var result = try adapter.parse(raw)
        result.replay = Data((adapter.replayPrefix + raw).utf8)
        return result
    }

    /// Prompt de planification propre à la famille : instructions d'outils, replay
    /// des échanges passés, puis préfixe de génération (raisonnement court).
    static func planningPrompt(model: LocalModelCatalog.Model, adapter: any LocalWebToolAdapting,
                               messages: [ChatMessage], systemPrompt: String,
                               exchanges: [WebToolExchange]) throws -> LocalModelPrompt {
        let base = try LocalModelPrompt.make(model: model, messages: messages,
                                             instructions: adapter.planningInstructions(systemPrompt: systemPrompt))
        guard base.text.hasSuffix(adapter.assistantSuffix) else { throw EudesError.invalidResponse }
        var text = String(base.text.dropLast(adapter.assistantSuffix.count))
        for exchange in exchanges {
            try adapter.appendReplay(of: exchange, to: &text)
        }
        // Follow the model's template for a tool-planning turn without a
        // lengthy reasoning preamble; preserve the prefix when replaying it.
        text += adapter.generationPrefix
        return LocalModelPrompt(text: text, images: base.images)
    }
}

private actor LocalPlanningOutput {
    private(set) var value = ""
    func set(_ text: String) { value = text }
}
