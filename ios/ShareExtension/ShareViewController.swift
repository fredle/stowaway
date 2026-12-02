import UIKit
import UniformTypeIdentifiers

/// Photos > Share > Stowaway. Copies up to 10 photos (downscaled, no metadata)
/// into the App Group, then opens Stowaway on them. If iOS does not let the
/// extension open the app, it says so; the app picks the photos up the next
/// time it comes to the front. Kept small: ImageIO only, one photo at a time.
final class ShareViewController: UIViewController {
    private let titleLabel = UILabel()
    private let bodyLabel = UILabel()
    private let spinner = UIActivityIndicatorView(style: .large)
    private let openButton = UIButton(type: .system)
    private let doneButton = UIButton(type: .system)
    private var batchURL: URL?
    private var started = false

    override func viewDidLoad() {
        super.viewDidLoad()
        buildUI()
        show(title: Self.text("ext.preparing"), body: nil, busy: true, canOpen: false)
    }

    override func viewDidAppear(_ animated: Bool) {
        super.viewDidAppear(animated)
        guard !started else { return }
        started = true
        Task { await collect() }
    }

    // MARK: Work

    private func collect() async {
        guard let root = SharedInbox.root(localFallback: false),
              let writer = SharedBatchWriter(root: root) else {
            show(title: Self.text("ext.failed"), body: nil, busy: false, canOpen: false)
            return
        }
        let providers = (extensionContext?.inputItems as? [NSExtensionItem] ?? [])
            .flatMap { $0.attachments ?? [] }
            .filter { $0.hasItemConformingToTypeIdentifier(UTType.image.identifier) }
        for provider in providers {
            if writer.isFull { break }
            await add(provider, to: writer)
        }
        guard writer.finish(), let url = SharedInbox.url(forBatch: writer.id) else {
            show(title: Self.text("ext.failed"), body: nil, busy: false, canOpen: false)
            return
        }
        batchURL = url
        if openHostApp(url) {
            // Give the switch a moment before the sheet goes away.
            try? await Task.sleep(nanoseconds: 400_000_000)
            extensionContext?.completeRequest(returningItems: nil)
        } else {
            show(title: Self.text("ext.ready"), body: Self.text("ext.openHint"), busy: false, canOpen: true)
        }
    }

    /// One photo: a file copy where the provider has one (Photos does), else
    /// data or an image object. Each photo is written before the next is read.
    private func add(_ provider: NSItemProvider, to writer: SharedBatchWriter) async {
        let type = UTType.image.identifier
        let done: Bool = await withCheckedContinuation { (cont: CheckedContinuation<Bool, Never>) in
            _ = provider.loadFileRepresentation(forTypeIdentifier: type) { url, _ in
                // The file is deleted when this handler returns, so read it here.
                guard let url else { cont.resume(returning: false); return }
                cont.resume(returning: writer.add(fileAt: url))
            }
        }
        if done { return }
        _ = await withCheckedContinuation { (cont: CheckedContinuation<Bool, Never>) in
            provider.loadItem(forTypeIdentifier: type, options: nil) { item, _ in
                var ok = false
                if let url = item as? URL {
                    ok = writer.add(fileAt: url)
                } else if let data = item as? Data {
                    ok = writer.add(data: data)
                } else if let image = item as? UIImage {
                    ok = writer.add(image: image)
                }
                cont.resume(returning: ok)
            }
        }
    }

    /// Share extensions have no official way to open their app. The
    /// application object up the responder chain does open it on current iOS;
    /// it is called through the runtime because the API is marked unavailable
    /// to extensions. false when that is not possible.
    private func openHostApp(_ url: URL) -> Bool {
        let selector = NSSelectorFromString("openURL:options:completionHandler:")
        var responder: UIResponder? = self
        while let current = responder {
            if let app = current as? UIApplication, app.responds(to: selector) {
                typealias OpenFunction = @convention(c) (AnyObject, Selector, NSURL, NSDictionary, AnyObject?) -> Void
                let function = unsafeBitCast(app.method(for: selector), to: OpenFunction.self)
                function(app, selector, url as NSURL, NSDictionary(), nil)
                return true
            }
            responder = current.next
        }
        return false
    }

    @objc private func openTapped() {
        guard let url = batchURL else { return }
        if openHostApp(url) {
            extensionContext?.completeRequest(returningItems: nil)
        } else {
            bodyLabel.text = Self.text("ext.openHint")
        }
    }

    @objc private func doneTapped() {
        extensionContext?.completeRequest(returningItems: nil)
    }

    // MARK: UI

    private func buildUI() {
        view.backgroundColor = UIColor(red: 20.0 / 255, green: 22.0 / 255, blue: 26.0 / 255, alpha: 1)
        overrideUserInterfaceStyle = .dark

        titleLabel.font = .preferredFont(forTextStyle: .title2)
        titleLabel.adjustsFontForContentSizeCategory = true
        titleLabel.textColor = .white
        titleLabel.textAlignment = .center
        titleLabel.numberOfLines = 0

        bodyLabel.font = .preferredFont(forTextStyle: .body)
        bodyLabel.adjustsFontForContentSizeCategory = true
        bodyLabel.textColor = UIColor(white: 0.75, alpha: 1)
        bodyLabel.textAlignment = .center
        bodyLabel.numberOfLines = 0

        spinner.color = .white
        spinner.hidesWhenStopped = true

        var open = UIButton.Configuration.filled()
        open.title = Self.text("ext.open")
        open.cornerStyle = .large
        open.baseBackgroundColor = UIColor(red: 232.0 / 255, green: 178.0 / 255, blue: 58.0 / 255, alpha: 1)
        open.baseForegroundColor = .black
        openButton.configuration = open
        openButton.addTarget(self, action: #selector(openTapped), for: .touchUpInside)

        var done = UIButton.Configuration.plain()
        done.title = Self.text("ext.done")
        done.baseForegroundColor = .white
        doneButton.configuration = done
        doneButton.addTarget(self, action: #selector(doneTapped), for: .touchUpInside)

        let stack = UIStackView(arrangedSubviews: [spinner, titleLabel, bodyLabel, openButton, doneButton])
        stack.axis = .vertical
        stack.spacing = 16
        stack.alignment = .fill
        stack.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(stack)
        NSLayoutConstraint.activate([
            stack.leadingAnchor.constraint(equalTo: view.layoutMarginsGuide.leadingAnchor, constant: 8),
            stack.trailingAnchor.constraint(equalTo: view.layoutMarginsGuide.trailingAnchor, constant: -8),
            stack.centerYAnchor.constraint(equalTo: view.centerYAnchor),
            openButton.heightAnchor.constraint(greaterThanOrEqualToConstant: 50),
        ])
    }

    private func show(title: String, body: String?, busy: Bool, canOpen: Bool) {
        titleLabel.text = title
        bodyLabel.text = body
        bodyLabel.isHidden = body == nil
        if busy { spinner.startAnimating() } else { spinner.stopAnimating() }
        openButton.isHidden = !canOpen
        doneButton.isHidden = busy
    }

    private static func text(_ key: String) -> String {
        NSLocalizedString(key, comment: "")
    }
}
