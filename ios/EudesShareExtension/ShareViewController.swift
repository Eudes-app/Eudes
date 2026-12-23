import UIKit
import UniformTypeIdentifiers

/// Share Extension pour partager du texte ou une URL vers Eudes (issue #167).
/// L'extension dépose le contenu dans une zone partagée (App Group) protégée ;
/// l'app principale l'importe dans le brouillon à l'ouverture suivante.
/// Aucun message n'est envoyé automatiquement.
final class ShareViewController: UIViewController {

    override func viewDidLoad() {
        super.viewDidLoad()
        processAttachments()
    }

    private func processAttachments() {
        guard let items = extensionContext?.inputItems as? [NSExtensionItem] else {
            completeRequest()
            return
        }

        var pending = items.count
        guard pending > 0 else {
            completeRequest()
            return
        }

        for item in items {
            guard let providers = item.attachments else { continue }
            for provider in providers {
                // Texte brut
                if provider.hasItemConformingToTypeIdentifier(UTType.plainText.identifier) {
                    provider.loadItem(forTypeIdentifier: UTType.plainText.identifier, options: nil) { [weak self] content, error in
                        if let text = content as? String {
                            ShareStore.shared.save(text: text)
                        }
                        pending -= 1
                        if pending == 0 { self?.completeRequest() }
                    }
                }
                // URL
                else if provider.hasItemConformingToTypeIdentifier(UTType.url.identifier) {
                    provider.loadItem(forTypeIdentifier: UTType.url.identifier, options: nil) { [weak self] content, error in
                        if let url = content as? URL {
                            ShareStore.shared.save(url: url.absoluteString)
                        }
                        pending -= 1
                        if pending == 0 { self?.completeRequest() }
                    }
                }
                else {
                    pending -= 1
                    if pending == 0 { completeRequest() }
                }
            }
        }
    }

    private func completeRequest() {
        extensionContext?.completeRequest(returningItems: nil, completionHandler: nil)
    }
}
