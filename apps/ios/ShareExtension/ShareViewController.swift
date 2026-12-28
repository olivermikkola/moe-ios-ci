import MoEKit
import UIKit
import UniformTypeIdentifiers

/// Receives a link or a sentence from any app. It writes a small file in the
/// shared container and leaves; MoE files it on the next foreground. No network
/// call and no token are needed here.
final class ShareViewController: UIViewController {
    private let icon = UILabel()
    private let titleLabel = UILabel()
    private let detail = UILabel()
    private let done = UIButton(type: .system)
    private var saved = false

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = .systemBackground
        icon.text = "M"
        icon.font = .systemFont(ofSize: 34, weight: .bold)
        icon.textAlignment = .center
        icon.layer.cornerRadius = 16
        icon.layer.masksToBounds = true
        icon.backgroundColor = .label
        icon.textColor = .systemBackground

        titleLabel.text = "Saving to MoE…"
        titleLabel.font = .preferredFont(forTextStyle: .title3)
        titleLabel.textAlignment = .center
        detail.text = "The link stays on this phone until MoE files it."
        detail.font = .preferredFont(forTextStyle: .footnote)
        detail.textColor = .secondaryLabel
        detail.textAlignment = .center
        detail.numberOfLines = 0

        done.setTitle("Done", for: .normal)
        done.titleLabel?.font = .preferredFont(forTextStyle: .headline)
        done.addTarget(self, action: #selector(close), for: .touchUpInside)
        done.isHidden = true

        let stack = UIStackView(arrangedSubviews: [icon, titleLabel, detail, done])
        stack.axis = .vertical
        stack.spacing = 16
        stack.alignment = .center
        stack.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(stack)
        NSLayoutConstraint.activate([
            stack.centerYAnchor.constraint(equalTo: view.centerYAnchor),
            stack.leadingAnchor.constraint(equalTo: view.leadingAnchor, constant: 32),
            stack.trailingAnchor.constraint(equalTo: view.trailingAnchor, constant: -32),
            icon.widthAnchor.constraint(equalToConstant: 64),
            icon.heightAnchor.constraint(equalToConstant: 64),
        ])
        load()
    }

    private func load() {
        guard let items = extensionContext?.inputItems as? [NSExtensionItem] else {
            finish(saved: false)
            return
        }
        let providers = items.flatMap { $0.attachments ?? [] }
        guard let provider = providers.first else {
            finish(saved: false)
            return
        }
        if provider.hasItemConformingToTypeIdentifier(UTType.url.identifier) {
            provider.loadItem(forTypeIdentifier: UTType.url.identifier, options: nil) { [weak self] value, _ in
                let url = (value as? URL)?.absoluteString ?? (value as? String)
                DispatchQueue.main.async { self?.save(url: url, text: nil) }
            }
        } else if provider.hasItemConformingToTypeIdentifier(UTType.plainText.identifier) {
            provider.loadItem(forTypeIdentifier: UTType.plainText.identifier, options: nil) { [weak self] value, _ in
                DispatchQueue.main.async { self?.save(url: nil, text: value as? String) }
            }
        } else if provider.hasItemConformingToTypeIdentifier(UTType.text.identifier) {
            provider.loadItem(forTypeIdentifier: UTType.text.identifier, options: nil) { [weak self] value, _ in
                DispatchQueue.main.async { self?.save(url: nil, text: value as? String) }
            }
        } else {
            finish(saved: false)
        }
    }

    private func save(url: String?, text: String?) {
        guard url != nil || text != nil else {
            finish(saved: false)
            return
        }
        let directory = FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: "group.com.olivermikkola.moe")
            ?? FileManager.default.temporaryDirectory
        SharedStore(directory: directory).addCapture(PendingCapture(url: url, text: text))
        finish(saved: true)
    }

    private func finish(saved: Bool) {
        self.saved = saved
        titleLabel.text = saved ? "Saved to MoE" : "Nothing to save"
        detail.text = saved
            ? "Open MoE to save the link to a page, or send the text to a chat."
            : "That item isn't a link or text."
        done.isHidden = false
    }

    @objc private func close() {
        extensionContext?.completeRequest(returningItems: nil)
    }
}
