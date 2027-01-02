import UIKit
import UniformTypeIdentifiers
import LoreCore

/// Lore in the share sheet: takes a place shared from Apple Maps or Google Maps and opens Lore on
/// "Save to Want to try" with a `lore://save?url=…` link (`MapsLink` in LoreCore). It shows nothing
/// of its own unless something goes wrong, and keeps nothing: there's no App Group.
final class ShareViewController: UIViewController {
    private var started = false

    override func viewDidAppear(_ animated: Bool) {
        super.viewDidAppear(animated)
        guard !started else { return }
        started = true
        Task { await handOff() }
    }

    private func handOff() async {
        let shared = await sharedItems()
        // With `LaunchFlags.reservationImport` off (every build) this is `MapsLink.saveLink`'s answer and
        // the words below are as they were. On, a reservation confirmation opens its review page.
        let flag = LaunchFlags.reservationImport
        guard let link = ReservationShareLink.handOff(sharedURLs: shared.urls, texts: shared.texts, flag: flag,
                                                      now: Date(), calendar: .current) else {
            if flag { return fail(ReservationCopy.notSharedTitle, ReservationCopy.notSharedLine) }
            return fail("Not a Maps link", "Share a place from Apple Maps or Google Maps to save it in Lore.")
        }
        guard await openApp(link) else {
            return fail("Couldn't open Lore", "Try sharing the place again.")
        }
        extensionContext?.completeRequest(returningItems: nil)
    }

    private func sharedItems() async -> (urls: [URL], texts: [String]) {
        var urls: [URL] = []
        var texts: [String] = []
        var captions: [String] = []
        for item in (extensionContext?.inputItems as? [NSExtensionItem]) ?? [] {
            for provider in item.attachments ?? [] {
                // Both when it has both: the text can name a place its short link doesn't.
                if provider.hasItemConformingToTypeIdentifier(UTType.url.identifier),
                   let url = await load(URL.self, from: provider) {
                    urls.append(url)
                }
                if provider.hasItemConformingToTypeIdentifier(UTType.plainText.identifier),
                   let text = await load(String.self, from: provider) {
                    texts.append(text)
                }
            }
            if let caption = item.attributedContentText?.string { captions.append(caption) }
        }
        // The shared text first: its first line is the place's name.
        return (urls, texts + captions)
    }

    private func load<T: _ObjectiveCBridgeable>(_ type: T.Type, from provider: NSItemProvider) async -> T?
    where T._ObjectiveCType: NSItemProviderReading {
        await withCheckedContinuation { done in
            _ = provider.loadObject(ofClass: type) { value, _ in done.resume(returning: value) }
        }
    }

    /// A share extension has no supported call that opens its app (`NSExtensionContext.open` is for
    /// other kinds of extension), so this finds the UIApplication up the responder chain and asks it.
    private func openApp(_ url: URL) async -> Bool {
        var responder: UIResponder? = self
        while let current = responder {
            if let application = current as? UIApplication {
                return await application.open(url, options: [:])
            }
            responder = current.next
        }
        return false
    }

    private func fail(_ title: String, _ message: String) {
        let alert = UIAlertController(title: title, message: message, preferredStyle: .alert)
        alert.addAction(UIAlertAction(title: "OK", style: .default) { [weak self] _ in
            self?.extensionContext?.completeRequest(returningItems: nil)
        })
        present(alert, animated: true)
    }
}
