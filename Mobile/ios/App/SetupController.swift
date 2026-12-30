import UIKit
#if !targetEnvironment(macCatalyst)
    import AVFoundation
    import VisionKit
#endif

/// The setup's icons. `check.sh` type-checks this file without UsualUI, so the app hands it the
/// package's Hugeicons (`RootController`).
@MainActor enum SetupIcons {
    static var image: (String, UIImage.SymbolConfiguration?) -> UIImage? = {
        UIImage(systemName: $0, withConfiguration: $1)
    }
}

enum PhonePalette {
    static let ink = UIColor(red: 24 / 255, green: 20 / 255, blue: 37 / 255, alpha: 1)
    static let lilac = UIColor(red: 186 / 255, green: 172 / 255, blue: 1, alpha: 1)
    static let accent = UIColor { traits in
        traits.userInterfaceStyle == .dark ? lilac : UIColor(red: 96 / 255, green: 70 / 255, blue: 172 / 255, alpha: 1)
    }
}

/// The native app chooses the origin. Only that server handles sign-in.
final class SetupController: UIViewController, UITextFieldDelegate {
    var chosen: ((ServerAddress) -> Void)?
    private let current: ServerAddress?
    private let scroll = UIScrollView()
    private let field = UITextField()
    private let input = UIStackView()
    private let problem = UILabel()
    private let connectButton = UIButton(type: .system)
    private let mark = UIImageView()
    private var lastViewport: CGSize = .zero

    init(current: ServerAddress?) {
        self.current = current
        super.init(nibName: nil, bundle: nil)
    }

    required init?(coder: NSCoder) { nil }

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = .systemGroupedBackground
        if current != nil {
            navigationItem.leftBarButtonItem = UIBarButtonItem(
                systemItem: .cancel, primaryAction: UIAction { [weak self] _ in self?.dismiss(animated: true) })
        }

        let title = label(current == nil ? "iolite" : "Change server", .largeTitle, color: .label)
        let rounded = title.font.fontDescriptor.withDesign(.rounded) ?? title.font.fontDescriptor
        title.font = UIFont(descriptor: rounded.withSymbolicTraits(.traitBold) ?? rounded, size: 0)
        title.accessibilityTraits = .header
        let help = label(
            current == nil
                ? "Turn on Tailscale to connect to your private server."
                : "Keep Tailscale connected if you use a private server.",
            .body)
        let heading = UIStackView(arrangedSubviews: [welcomeMark(), title, help])
        heading.axis = .vertical
        heading.alignment = .center
        heading.spacing = 8
        heading.setCustomSpacing(20, after: mark)

        let caption = label("Server address", .subheadline, color: .secondaryLabel)
        caption.textAlignment = .natural
        caption.isAccessibilityElement = false // The field speaks this label.
        configureAddress()
        problem.font = .preferredFont(forTextStyle: .callout)
        problem.adjustsFontForContentSizeCategory = true
        problem.textColor = .systemRed
        problem.numberOfLines = 0
        problem.isHidden = true
        problem.setContentCompressionResistancePriority(.required, for: .vertical)
        let form = UIStackView(arrangedSubviews: [caption, input, problem])
        form.axis = .vertical
        form.spacing = 8

        var style = UIButton.Configuration.filled()
        style.title = current == nil ? "Connect" : "Continue"
        style.titleLineBreakMode = .byWordWrapping
        style.buttonSize = .large
        style.cornerStyle = .capsule
        style.baseBackgroundColor = PhonePalette.lilac
        style.baseForegroundColor = PhonePalette.ink
        style.image = SetupIcons.image("arrow.forward", nil)
        style.imagePlacement = .trailing
        style.imagePadding = 8
        connectButton.configuration = style
        connectButton.heightAnchor.constraint(greaterThanOrEqualToConstant: 54).isActive = true
        connectButton.addAction(UIAction { [weak self] _ in self?.connect() }, for: .touchUpInside)

        let stack = UIStackView(arrangedSubviews: [heading, form, connectButton])
        #if !targetEnvironment(macCatalyst)
            if DataScannerViewController.isSupported {
                var scanStyle = UIButton.Configuration.tinted()
                scanStyle.title = "Scan Code"
                scanStyle.image = UIImage(systemName: "qrcode.viewfinder")
                scanStyle.imagePadding = 8
                scanStyle.baseForegroundColor = PhonePalette.accent
                scanStyle.cornerStyle = .capsule
                let scan = UIButton(configuration: scanStyle, primaryAction: UIAction { [weak self] _ in
                    self?.scanCode()
                })
                scan.heightAnchor.constraint(greaterThanOrEqualToConstant: 54).isActive = true
                stack.insertArrangedSubview(scan, at: 1)
                stack.insertArrangedSubview(label("On your Mac, open Settings → General → Connect Phone by QR.", .footnote), at: 2)
                stack.setCustomSpacing(8, after: scan)
            }
        #endif
        stack.axis = .vertical
        stack.spacing = 20
        stack.setCustomSpacing(30, after: heading)
        if current != nil {
            let warning = label(
                "Changing servers signs you out and removes drafts and offline chats from this device.", .footnote)
            stack.addArrangedSubview(warning)
        } else {
            stack.addArrangedSubview(label("Independent. Not affiliated with Nous Research.", .footnote))
        }
        stack.translatesAutoresizingMaskIntoConstraints = false
        scroll.keyboardDismissMode = .interactive
        scroll.contentInsetAdjustmentBehavior = .never
        scroll.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(scroll)
        scroll.addSubview(stack)

        // Center a short form. Let large text and landscape keyboards make it scroll instead.
        let safe = view.safeAreaLayoutGuide
        let content = scroll.contentLayoutGuide
        let frame = scroll.frameLayoutGuide
        let height = content.heightAnchor.constraint(equalTo: frame.heightAnchor)
        height.priority = .fittingSizeLevel
        let width = stack.widthAnchor.constraint(equalTo: frame.widthAnchor, constant: -48)
        width.priority = UILayoutPriority(999)
        NSLayoutConstraint.activate([
            scroll.topAnchor.constraint(equalTo: safe.topAnchor),
            scroll.leadingAnchor.constraint(equalTo: safe.leadingAnchor),
            scroll.trailingAnchor.constraint(equalTo: safe.trailingAnchor),
            scroll.bottomAnchor.constraint(equalTo: view.keyboardLayoutGuide.topAnchor),
            content.widthAnchor.constraint(equalTo: frame.widthAnchor),
            content.heightAnchor.constraint(greaterThanOrEqualTo: frame.heightAnchor),
            height, width,
            stack.widthAnchor.constraint(lessThanOrEqualToConstant: 440),
            stack.centerXAnchor.constraint(equalTo: content.centerXAnchor),
            stack.centerYAnchor.constraint(equalTo: content.centerYAnchor),
            stack.topAnchor.constraint(greaterThanOrEqualTo: content.topAnchor, constant: 18),
            stack.bottomAnchor.constraint(lessThanOrEqualTo: content.bottomAnchor, constant: -18),
        ])
        registerForTraitChanges([UITraitUserInterfaceStyle.self, UITraitAccessibilityContrast.self]) {
            (controller: SetupController, _: UITraitCollection) in controller.updateOutline()
        }
        edited()
    }

    private func welcomeMark() -> UIImageView {
        let art = current == nil ? UIImage(named: "IoLaunch") : nil
        let symbol = current == nil ? "bubble.left.and.bubble.right.fill" : "server.rack"
        mark.image = art ?? SetupIcons.image(symbol, UIImage.SymbolConfiguration(pointSize: 34))
        mark.contentMode = art == nil ? .center : .scaleAspectFill
        mark.tintColor = PhonePalette.ink
        mark.backgroundColor = PhonePalette.lilac
        mark.layer.cornerCurve = .continuous
        mark.layer.cornerRadius = 19
        mark.clipsToBounds = true
        mark.isAccessibilityElement = false
        let height = mark.heightAnchor.constraint(equalToConstant: 80)
        height.priority = UILayoutPriority(999) // UIStackView collapses the mark in landscape.
        NSLayoutConstraint.activate([height, mark.widthAnchor.constraint(equalTo: mark.heightAnchor)])
        return mark
    }

    private func configureAddress() {
        field.text = current?.origin
        field.placeholder = "https://bot.example.ts.net"
        field.accessibilityLabel = "Server address"
        field.accessibilityHint = "Enter the address without a page or sign-in details."
        field.font = .preferredFont(forTextStyle: .body)
        field.adjustsFontForContentSizeCategory = true
        field.keyboardType = .URL
        field.textContentType = .URL
        field.autocapitalizationType = .none
        field.autocorrectionType = .no
        field.smartDashesType = .no
        field.smartQuotesType = .no
        field.spellCheckingType = .no
        field.returnKeyType = .go
        field.clearButtonMode = .whileEditing
        field.delegate = self
        field.semanticContentAttribute = .forceLeftToRight
        field.textAlignment = .left
        field.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        field.heightAnchor.constraint(greaterThanOrEqualToConstant: 44).isActive = true
        field.addTarget(self, action: #selector(edited), for: .editingChanged)

        // The system handles paste only after an explicit tap. Always let the
        // owner inspect the resulting address before connecting or switching.
        let pasteStyle = UIPasteControl.Configuration()
        pasteStyle.displayMode = .iconOnly
        pasteStyle.baseForegroundColor = .label
        pasteStyle.baseBackgroundColor = .tertiarySystemFill
        let paste = UIPasteControl(configuration: pasteStyle)
        paste.target = field
        paste.accessibilityLabel = "Paste server address"
        paste.widthAnchor.constraint(equalToConstant: 44).isActive = true
        paste.heightAnchor.constraint(equalToConstant: 44).isActive = true
        input.addArrangedSubview(field)
        input.addArrangedSubview(paste)
        input.alignment = .center
        input.spacing = 4
        input.directionalLayoutMargins = .init(top: 6, leading: 16, bottom: 6, trailing: 6)
        input.isLayoutMarginsRelativeArrangement = true
        input.backgroundColor = .secondarySystemGroupedBackground
        input.layer.cornerCurve = .continuous
        input.layer.cornerRadius = 17
    }

    override func viewDidLayoutSubviews() {
        super.viewDidLayoutSubviews()
        let compact = traitCollection.verticalSizeClass == .compact
        if mark.isHidden != compact { mark.isHidden = compact }
        guard lastViewport != scroll.bounds.size else { return }
        lastViewport = scroll.bounds.size
        if field.isFirstResponder { revealField() }
    }

    private func revealField() {
        let rect = input.convert(input.bounds, to: scroll)
        let last: UIView = problem.isHidden ? connectButton : problem
        let bottom = last.convert(last.bounds, to: scroll).maxY
        let height = max(rect.height, min(bottom - rect.minY + 16, scroll.bounds.height - 12))
        scroll.scrollRectToVisible(CGRect(x: rect.minX, y: rect.minY - 8, width: rect.width, height: height), animated: false)
    }

    private func updateOutline() {
        let color: UIColor = !problem.isHidden ? .systemRed : field.isFirstResponder ? PhonePalette.accent : .separator
        input.layer.borderColor = color.resolvedColor(with: traitCollection).cgColor
        input.layer.borderWidth = field.isFirstResponder || !problem.isHidden ? 1.5 : 0.5
    }

    @objc private func edited() {
        problem.isHidden = true
        let hasText = !(field.text ?? "").trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        connectButton.isEnabled = hasText
        if current != nil {
            connectButton.configuration?.title = (try? ServerAddress(field.text ?? "")) == current ? "Done" : "Continue"
        }
        updateOutline()
    }

    func textFieldDidBeginEditing(_ textField: UITextField) {
        updateOutline()
        revealField()
    }

    func textFieldDidEndEditing(_ textField: UITextField) { updateOutline() }

    func textFieldShouldReturn(_ textField: UITextField) -> Bool {
        connect()
        return false
    }

    private func connect() {
        guard presentedViewController == nil else { return }
        do {
            let address = try ServerAddress(field.text ?? "")
            problem.isHidden = true
            if address == current || (current == nil && address.isTailnet) { return finish(address) }
            field.resignFirstResponder()
            let changing = current != nil
            var message = address.origin
            if !address.isTailnet {
                message += "\n\nThis isn’t a Tailscale address. The server operator can read your chats and sign-in details. Continue only if you run it yourself."
            }
            if changing {
                message += "\n\nSwitching signs you out and removes drafts and offline chats from this device."
            }
            let alert = UIAlertController(
                title: changing ? "Change server?" : "Is this your server?", message: message, preferredStyle: .alert)
            alert.addAction(UIAlertAction(title: "Cancel", style: .cancel))
            alert.addAction(
                UIAlertAction(title: changing ? "Change Server" : "It’s Mine", style: changing ? .destructive : .default) {
                    [weak self] _ in self?.finish(address)
                })
            present(alert, animated: true)
        } catch {
            problem.text = error.words
            problem.isHidden = false
            field.becomeFirstResponder()
            updateOutline()
            view.layoutIfNeeded()
            revealField()
            UIAccessibility.post(notification: .announcement, argument: error.words)
        }
    }

    private func finish(_ address: ServerAddress) {
        field.resignFirstResponder()
        chosen?(address)
    }

    private func label(_ text: String, _ style: UIFont.TextStyle, color: UIColor = .secondaryLabel) -> UILabel {
        let label = UILabel()
        label.text = text
        label.font = .preferredFont(forTextStyle: style)
        label.adjustsFontForContentSizeCategory = true
        label.textColor = color
        label.textAlignment = .center
        label.numberOfLines = 0
        label.lineBreakMode = .byWordWrapping
        label.setContentCompressionResistancePriority(.required, for: .vertical)
        return label
    }
}

#if !targetEnvironment(macCatalyst)
    extension SetupController: DataScannerViewControllerDelegate {
        private func scanCode() {
            field.resignFirstResponder()
            Task { [weak self] in
                let allowed = await AVCaptureDevice.requestAccess(for: .video)
                guard let self, viewIfLoaded?.window != nil, presentedViewController == nil else { return }
                guard allowed && DataScannerViewController.isAvailable else {
                    return cameraProblem(denied: AVCaptureDevice.authorizationStatus(for: .video) == .denied)
                }
                let scanner = DataScannerViewController(
                    recognizedDataTypes: [.barcode(symbologies: [.qr])], qualityLevel: .balanced,
                    isHighFrameRateTrackingEnabled: false, isHighlightingEnabled: true)
                scanner.delegate = self
                scanner.title = "Scan Code"
                scanner.navigationItem.leftBarButtonItem = UIBarButtonItem(
                    systemItem: .cancel, primaryAction: UIAction { [weak scanner] _ in
                        scanner?.delegate = nil
                        scanner?.stopScanning()
                        scanner?.dismiss(animated: true)
                    })
                let navigation = UINavigationController(rootViewController: scanner)
                navigation.modalPresentationStyle = .fullScreen
                present(navigation, animated: true) { [weak self, weak scanner] in
                    do { try scanner?.startScanning() }
                    catch { scanner?.dismiss(animated: true) { self?.cameraProblem(denied: false) } }
                }
            }
        }

        private func cameraProblem(denied: Bool) {
            let alert = UIAlertController(
                title: "Camera unavailable",
                message: denied ? "Allow camera access in Settings or type your server address." : "Try again or type your server address.",
                preferredStyle: .alert)
            if denied {
                alert.addAction(UIAlertAction(title: "Open Settings", style: .default) { _ in
                    if let url = URL(string: UIApplication.openSettingsURLString) { UIApplication.shared.open(url) }
                })
            }
            alert.addAction(UIAlertAction(title: "Close", style: .cancel))
            present(alert, animated: true)
        }

        func dataScanner(
            _ scanner: DataScannerViewController, didAdd addedItems: [RecognizedItem], allItems: [RecognizedItem]
        ) {
            guard scanner.delegate != nil else { return }
            for case .barcode(let code) in addedItems {
                guard let text = code.payloadStringValue, let address = ServerAddress.scanned(text) else {
                    scanner.navigationItem.prompt = "Use the code from Connect Phone by QR."
                    continue
                }
                scanner.delegate = nil
                scanner.stopScanning()
                scanner.dismiss(animated: true) { [weak self] in
                    self?.field.text = address.origin
                    self?.edited()
                    self?.connect()
                }
                return
            }
        }

        func dataScanner(_ scanner: DataScannerViewController, becameUnavailableWithError error: DataScannerViewController.ScanningUnavailable) {
            scanner.delegate = nil
            scanner.dismiss(animated: true) { [weak self] in self?.cameraProblem(denied: false) }
        }
    }
#endif
