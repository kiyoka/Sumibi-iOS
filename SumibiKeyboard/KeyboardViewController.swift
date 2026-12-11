import SumibiCore
import UIKit
import FoundationModels

private final class AudioFeedbackInputView: UIInputView, UIInputViewAudioFeedback {
    var enableInputClicksWhenVisible: Bool {
        true
    }
}

private final class EmberGlassSurfaceView: UIView {
    private let effectView: UIVisualEffectView
    private let highlightLayer = CAGradientLayer()

    init(tintColor: UIColor, interactive: Bool) {
        if #available(iOS 26.0, *) {
            let glass = UIGlassEffect(style: .regular)
            glass.tintColor = tintColor
            glass.isInteractive = interactive
            effectView = UIVisualEffectView(effect: glass)
        } else {
            effectView = UIVisualEffectView(effect: nil)
        }
        super.init(frame: .zero)

        isUserInteractionEnabled = false
        accessibilityElementsHidden = true
        layer.cornerCurve = .continuous
        layer.borderWidth = 0.8
        effectView.isUserInteractionEnabled = false
        effectView.tintColor = tintColor
        tintAdjustmentMode = .normal
        self.tintColor = tintColor
        effectView.translatesAutoresizingMaskIntoConstraints = false
        addSubview(effectView)
        NSLayoutConstraint.activate([
            effectView.topAnchor.constraint(equalTo: topAnchor),
            effectView.leadingAnchor.constraint(equalTo: leadingAnchor),
            effectView.trailingAnchor.constraint(equalTo: trailingAnchor),
            effectView.bottomAnchor.constraint(equalTo: bottomAnchor),
        ])

        highlightLayer.colors = [
            UIColor.white.withAlphaComponent(0.70).cgColor,
            UIColor.white.withAlphaComponent(0.12).cgColor,
            UIColor.clear.cgColor,
            UIColor.white.withAlphaComponent(0.20).cgColor,
        ]
        highlightLayer.locations = [0, 0.18, 0.58, 1]
        highlightLayer.startPoint = CGPoint(x: 0.05, y: 0)
        highlightLayer.endPoint = CGPoint(x: 0.95, y: 1)
        layer.addSublayer(highlightLayer)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        let radius = min(bounds.height / 2, 15)
        layer.cornerRadius = radius
        effectView.layer.cornerCurve = .continuous
        effectView.layer.cornerRadius = radius
        effectView.clipsToBounds = true
        highlightLayer.frame = bounds
        highlightLayer.cornerRadius = radius
        layer.borderColor = UIColor.white.withAlphaComponent(0.48)
            .resolvedColor(with: traitCollection)
            .cgColor
    }
}

private final class HorizontalCandidateStripView: UIView, UIGestureRecognizerDelegate {
    private let contentView: UIView
    private var contentLeadingConstraint: NSLayoutConstraint!
    private var panStartOffset: CGFloat = 0

    init(contentView: UIView) {
        self.contentView = contentView
        super.init(frame: .zero)

        clipsToBounds = true
        contentView.translatesAutoresizingMaskIntoConstraints = false
        addSubview(contentView)
        contentLeadingConstraint = contentView.leadingAnchor.constraint(equalTo: leadingAnchor)
        NSLayoutConstraint.activate([
            contentLeadingConstraint,
            contentView.topAnchor.constraint(equalTo: topAnchor),
            contentView.bottomAnchor.constraint(equalTo: bottomAnchor),
        ])

        let panGesture = UIPanGestureRecognizer(target: self, action: #selector(handlePan(_:)))
        panGesture.delegate = self
        addGestureRecognizer(panGesture)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        updateOffset(contentLeadingConstraint.constant)
    }

    func resetOffset() {
        contentLeadingConstraint.constant = 0
    }

    override func gestureRecognizerShouldBegin(_ gestureRecognizer: UIGestureRecognizer) -> Bool {
        guard let panGesture = gestureRecognizer as? UIPanGestureRecognizer else {
            return true
        }
        let velocity = panGesture.velocity(in: self)
        return contentView.bounds.width > bounds.width && abs(velocity.x) > abs(velocity.y)
    }

    @objc private func handlePan(_ gestureRecognizer: UIPanGestureRecognizer) {
        switch gestureRecognizer.state {
        case .began:
            panStartOffset = contentLeadingConstraint.constant
        case .changed, .ended, .cancelled:
            let translation = gestureRecognizer.translation(in: self)
            updateOffset(panStartOffset + translation.x)
        default:
            break
        }
    }

    private func updateOffset(_ proposedOffset: CGFloat) {
        let minimumOffset = min(0, bounds.width - contentView.bounds.width)
        contentLeadingConstraint.constant = min(0, max(minimumOffset, proposedOffset))
    }
}

final class KeyboardViewController: UIInputViewController {
    private enum LayoutMetrics {
        static let keyHorizontalInset: CGFloat = 2
        static let keyHorizontalSpacing: CGFloat = 2
        static let portraitRowSpacing: CGFloat = 3
        static let landscapeRowSpacing: CGFloat = 2
        static let portraitSectionSpacing: CGFloat = 4
        static let landscapeSectionSpacing: CGFloat = 2
        static let portraitKeyRowsHeight: CGFloat = 296
        static let landscapeKeyRowsHeight: CGFloat = 176
        static let portraitBottomInset: CGFloat = 4
        static let landscapeBottomInset: CGFloat = 2
    }

    private enum KeyPressAnimationMetrics {
        static let normalLabelFontSize: CGFloat = 20
        static let pressedScale: CGFloat = 1.6
        static let pressDuration: TimeInterval = 0.06
        static let releaseApproachDuration: TimeInterval = 0.12
        static let releaseSettleDuration: TimeInterval = 0.06
        static let releaseSettleScale: CGFloat = 1.04
        static let afterglowOpacity: Float = 0.52
        static let afterglowRadius: CGFloat = 9
        static let afterglowFadeDuration: TimeInterval = 0.24
    }

    private enum KeyRepeatMetrics {
        static let initialDelay: TimeInterval = 0.5
        static let interval: TimeInterval = 0.075
    }

    private enum EmberGlassMetrics {
        static let candidateAppearanceDuration: TimeInterval = 0.22
        static let candidateAppearanceDelay: TimeInterval = 0.035
        static let shimmerDuration: TimeInterval = 0.9
        static let shimmerFadeOutDuration: TimeInterval = 0.36
    }

    private enum RepeatableKeyKind {
        case letter
        case symbol
        case number
        case delete
        case space
    }

    private struct CandidateSession {
        let original: String
        let undoOriginal: String
        let surroundingContext: String
        var options: [String]
        var current: String
        var hasRequestedAdditionalCandidates: Bool
        var dictionaryCandidates: Set<String> = []
    }

    private struct UndoRecord {
        let original: String
        var replacement: String
    }

    private struct SelectedTextSnapshot {
        let source: String
        let contextBefore: String
        let contextAfter: String
        let documentIdentifier: UUID
    }

    private lazy var sharedSettings = SharedSettingsStore()
    private static let supplementalDictionary = SupplementalCandidateDictionary.load(
        from: Bundle(for: KeyboardViewController.self)
    )
    private let hapticFeedbackGenerator = UIImpactFeedbackGenerator(style: .light)
    private let conversionCompletionFeedbackGenerator = UIImpactFeedbackGenerator(style: .medium)
    private let candidateStack = UIStackView()
    private let candidateMessageStack = UIStackView()
    private weak var candidateBar: UIView?
    private weak var candidateStripView: HorizontalCandidateStripView?
    private var candidateBarShimmerView: UIView?
    private let gameEffect = KeyboardGameEffectView()
    private let gameCelebrationOverlay = UIView()
    private var isCatCelebrating = false
    private weak var gameCharacterButton: UIButton?
    private weak var candidateIconView: UIImageView?
    private var candidateIconWidthConstraint: NSLayoutConstraint?
    private var candidateStripTrailingConstraint: NSLayoutConstraint?
    private var candidateMessageTrailingConstraint: NSLayoutConstraint?
    private var gameEnergy = KeyboardGameEnergy()
    private var gameEnergyTimer: Timer?
    private var gameDocumentIdentifier: UUID?
    private var isGameModeEnabled = false
    private var gameTheme = KeyboardGameTheme.rpgDragon
    private weak var convertButtonGlassSurface: EmberGlassSurfaceView?
    private var letterButtons: [UIButton] = []
    private var compositionTracker = CompositionTracker()
    private var pendingConversion: ConversionSnapshot?
    private var candidateSession: CandidateSession?
    private var undoRecord: UndoRecord?
    private var retrySnapshot: ConversionSnapshot?
    private var retrySelectedTextSnapshot: SelectedTextSnapshot?
    private var additionalCandidateErrorMessage: String?
    private var candidateRouteMessage: String?
    private var conversionTask: Task<Void, Never>?
#if DEBUG
    private var pccProbeTask: Task<Void, Never>?
#endif
    private var activeRequestID: UUID?
    private var convertButton: UIButton?
    private var normalSpaceWidthConstraint: NSLayoutConstraint?
    private var selectedSpaceWidthConstraint: NSLayoutConstraint?
    private var normalConvertWidthConstraint: NSLayoutConstraint?
    private var selectedConvertWidthConstraint: NSLayoutConstraint?
    private var conversionKeyLabel = ConversionKeyLabel.normal
    private var convertButtonEmberLevel = -1
    private var keyRowsStack: UIStackView?
    private var candidateBarHeightConstraint: NSLayoutConstraint?
    private var candidateBarBottomSpacingConstraint: NSLayoutConstraint?
    private var keyRowsHeightConstraint: NSLayoutConstraint?
    private var keyRowsBottomConstraint: NSLayoutConstraint?
    private var keyboardHeightConstraint: NSLayoutConstraint?
    private var numberDividerCenterYConstraint: NSLayoutConstraint?
    private var symbolPanelBottomSpacingConstraint: NSLayoutConstraint?
    private var symbolPanelHeightConstraint: NSLayoutConstraint?
    private var symbolPanel: UIStackView?
    private var symbolToggleButton: UIButton?
    private var repeatableKeyKinds: [ObjectIdentifier: RepeatableKeyKind] = [:]
    private let keyClickSoundPlayer = KeyClickSoundPlayer()
    private var pressedLabelOverlays: [ObjectIdentifier: UILabel] = [:]
    private var keyAnimationGenerations: [ObjectIdentifier: UInt] = [:]
    private var keyPressStartTimes: [ObjectIdentifier: CFTimeInterval] = [:]
    private var keyRepeatTimer: Timer?
    private weak var repeatingButton: UIButton?
    private var isCandidateSelectionAnimating = false
    private var isEmberConversionActive = false
    private var isCollapsingSymbolPanel = false
    private var isSymbolPanelExpanded = false
    private var isShifted = false

    override func loadView() {
        let keyboardInputView = AudioFeedbackInputView(
            frame: .zero,
            inputViewStyle: .keyboard
        )
        inputView = keyboardInputView
        view = keyboardInputView
    }

    override func viewDidLoad() {
        super.viewDidLoad()
        _ = sharedSettings?.loadProviderConfiguration()
        configureKeyboard()
        NotificationCenter.default.addObserver(
            self,
            selector: #selector(gameReduceMotionChanged),
            name: UIAccessibility.reduceMotionStatusDidChangeNotification,
            object: nil
        )
    }

    override func viewWillAppear(_ animated: Bool) {
        super.viewWillAppear(animated)
        if hasFullAccess, sharedSettings?.loadKeyClickSoundEnabled() ?? true {
            keyClickSoundPlayer.prepare()
        }
        refreshGamePreferences()
    }

    override func viewWillDisappear(_ animated: Bool) {
        super.viewWillDisappear(animated)
        stopKeyRepeat()
        keyClickSoundPlayer.suspend()
        stopGameEnergyUpdates()
        gameEnergy.reset()
        gameDocumentIdentifier = nil
        gameEffect.stop()
        setSymbolPanelExpanded(false, animated: false)
        conversionTask?.cancel()
        conversionTask = nil
#if DEBUG
        pccProbeTask?.cancel()
        pccProbeTask = nil
#endif
        activeRequestID = nil
        compositionTracker.reset()
        pendingConversion = nil
        candidateSession = nil
        undoRecord = nil
        retrySnapshot = nil
        retrySelectedTextSnapshot = nil
        additionalCandidateErrorMessage = nil
        candidateRouteMessage = nil
        isEmberConversionActive = false
        stopCandidateBarShimmer()
        refreshConvertButton()
    }

    override func textDidChange(_ textInput: UITextInput?) {
        super.textDidChange(textInput)
        if let gameDocumentIdentifier,
           gameDocumentIdentifier != textDocumentProxy.documentIdentifier {
            stopGameEnergyUpdates()
            gameEnergy.reset()
            self.gameDocumentIdentifier = nil
            gameEffect.setCharge(0, animated: false)
            gameEffect.fadeRelease()
        }
        refreshConvertButton()
    }

    override func selectionDidChange(_ textInput: UITextInput?) {
        super.selectionDidChange(textInput)
        refreshConvertButton()
    }

    override func viewDidLayoutSubviews() {
        super.viewDidLayoutSubviews()
        updateKeyboardHeight()
        layoutCandidateBarShimmer()
        gameEffect.updateCelebrationLayout()
    }

    private func configureKeyboard() {
        view.backgroundColor = .systemGray5
        view.layer.cornerCurve = .continuous
        view.layer.maskedCorners = [.layerMinXMinYCorner, .layerMaxXMinYCorner]
        view.layer.masksToBounds = true

        let numberRow = makeNumberRow()
        let keyRows = UIStackView(arrangedSubviews: [
            numberRow,
            makeLetterRow(["q", "w", "e", "r", "t", "y", "u", "i", "o", "p"]),
            makeSecondRow(),
            makeThirdRow(),
            makeSymbolRow(),
            makeBottomRow(),
        ])
        keyRows.axis = .vertical
        keyRows.spacing = LayoutMetrics.portraitRowSpacing
        keyRows.distribution = .fillEqually
        keyRows.translatesAutoresizingMaskIntoConstraints = false
        keyRowsStack = keyRows
        addNumberDivider(to: keyRows, below: numberRow)

        let candidateBar = makeCandidateBar()
        candidateBar.translatesAutoresizingMaskIntoConstraints = false
        let symbolPanel = makeExpandedSymbolPanel()
        symbolPanel.translatesAutoresizingMaskIntoConstraints = false
        symbolPanel.alpha = 0
        symbolPanel.isUserInteractionEnabled = false
        symbolPanel.accessibilityElementsHidden = true
        self.symbolPanel = symbolPanel

        view.addSubview(candidateBar)
        view.addSubview(symbolPanel)
        view.addSubview(keyRows)
        gameCelebrationOverlay.isOpaque = false
        gameCelebrationOverlay.isHidden = true
        gameCelebrationOverlay.isUserInteractionEnabled = false
        gameCelebrationOverlay.accessibilityElementsHidden = true
        gameCelebrationOverlay.backgroundColor = .clear
        gameCelebrationOverlay.clipsToBounds = true
        gameCelebrationOverlay.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(gameCelebrationOverlay)
        gameEffect.configureCatCelebration(in: gameCelebrationOverlay) { [weak self] active in
            guard let self else { return }
            self.isCatCelebrating = active
            self.updateKeyboardHeight()
            self.view.setNeedsLayout()
        }
        let candidateBarHeightConstraint = candidateBar.heightAnchor.constraint(equalToConstant: 40)
        let candidateBarBottomSpacingConstraint = candidateBar.bottomAnchor.constraint(
            equalTo: symbolPanel.topAnchor
        )
        let keyRowsHeightConstraint = keyRows.heightAnchor.constraint(
            equalToConstant: LayoutMetrics.portraitKeyRowsHeight
        )
        let keyRowsBottomConstraint = keyRows.bottomAnchor.constraint(
            equalTo: view.bottomAnchor,
            constant: -LayoutMetrics.portraitBottomInset
        )
        let keyboardHeightConstraint = view.heightAnchor.constraint(equalToConstant: 352)
        let symbolPanelHeightConstraint = symbolPanel.heightAnchor.constraint(equalToConstant: 0)
        let symbolPanelBottomSpacingConstraint = symbolPanel.bottomAnchor.constraint(
            equalTo: keyRows.topAnchor,
            constant: -8
        )
        self.candidateBarHeightConstraint = candidateBarHeightConstraint
        self.candidateBar = candidateBar
        self.candidateBarBottomSpacingConstraint = candidateBarBottomSpacingConstraint
        self.keyRowsHeightConstraint = keyRowsHeightConstraint
        self.keyRowsBottomConstraint = keyRowsBottomConstraint
        self.keyboardHeightConstraint = keyboardHeightConstraint
        self.symbolPanelHeightConstraint = symbolPanelHeightConstraint
        self.symbolPanelBottomSpacingConstraint = symbolPanelBottomSpacingConstraint
        NSLayoutConstraint.activate([
            gameCelebrationOverlay.topAnchor.constraint(equalTo: view.topAnchor),
            gameCelebrationOverlay.bottomAnchor.constraint(equalTo: view.bottomAnchor),
            gameCelebrationOverlay.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            gameCelebrationOverlay.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            candidateBarHeightConstraint,
            candidateBar.leadingAnchor.constraint(equalTo: view.leadingAnchor, constant: 6),
            candidateBar.trailingAnchor.constraint(equalTo: view.trailingAnchor, constant: -6),
            candidateBarBottomSpacingConstraint,
            symbolPanel.leadingAnchor.constraint(
                equalTo: view.leadingAnchor,
                constant: LayoutMetrics.keyHorizontalInset
            ),
            symbolPanel.trailingAnchor.constraint(
                equalTo: view.trailingAnchor,
                constant: -LayoutMetrics.keyHorizontalInset
            ),
            symbolPanelBottomSpacingConstraint,
            keyRows.leadingAnchor.constraint(
                equalTo: view.leadingAnchor,
                constant: LayoutMetrics.keyHorizontalInset
            ),
            keyRows.trailingAnchor.constraint(
                equalTo: view.trailingAnchor,
                constant: -LayoutMetrics.keyHorizontalInset
            ),
            keyRowsHeightConstraint,
            keyRowsBottomConstraint,
            keyboardHeightConstraint,
            symbolPanelHeightConstraint,
        ])
        updateKeyboardHeight()
        showCandidateMessage("ローマ字を入力して変換")
    }

    private func updateKeyboardHeight() {
        let isLandscape = (view.window?.windowScene?.interfaceOrientation.isLandscape)
            ?? (traitCollection.verticalSizeClass == .compact)
        view.layer.cornerRadius = isLandscape ? 12 : 16
        let normalHeight: CGFloat = isLandscape ? 216 : 352
        let sectionSpacing = isLandscape
            ? LayoutMetrics.landscapeSectionSpacing
            : LayoutMetrics.portraitSectionSpacing
        let expandedPanelHeight: CGFloat = isLandscape ? 84 : 112
        let expandedExtraHeight = expandedPanelHeight + sectionSpacing
        let barHeight: CGFloat = isLandscape ? 32 : 40
        let hasLargeCatPose = isGameModeEnabled && gameTheme == .persianCat
        keyboardHeightConstraint?.constant = normalHeight
            + ((isSymbolPanelExpanded || isCollapsingSymbolPanel) ? expandedExtraHeight : 0)
        symbolPanelHeightConstraint?.constant = isSymbolPanelExpanded
            ? expandedPanelHeight
            : 0
        candidateBarHeightConstraint?.constant = barHeight
        let trailingInset: CGFloat = hasLargeCatPose
            ? (isCatCelebrating ? CatCelebrationLayout.trailingInset(barHeight: barHeight) : 54) : 8
        candidateStripTrailingConstraint?.constant = -trailingInset
        candidateMessageTrailingConstraint?.constant = -trailingInset
        candidateBarBottomSpacingConstraint?.constant = isSymbolPanelExpanded
            ? -sectionSpacing
            : 0
        keyRowsHeightConstraint?.constant = isLandscape
            ? LayoutMetrics.landscapeKeyRowsHeight
            : LayoutMetrics.portraitKeyRowsHeight
        keyRowsBottomConstraint?.constant = isLandscape
            ? -LayoutMetrics.landscapeBottomInset
            : -LayoutMetrics.portraitBottomInset
        symbolPanelBottomSpacingConstraint?.constant = -sectionSpacing
        keyRowsStack?.spacing = isLandscape
            ? LayoutMetrics.landscapeRowSpacing
            : LayoutMetrics.portraitRowSpacing
        numberDividerCenterYConstraint?.constant = (keyRowsStack?.spacing ?? 0) / 2
        symbolPanel?.spacing = LayoutMetrics.keyHorizontalSpacing
    }

    private func addNumberDivider(to keyRows: UIStackView, below numberRow: UIView) {
        let divider = UIView()
        divider.backgroundColor = UIColor { traits in
            traits.userInterfaceStyle == .dark ? .systemGray2 : .systemGray
        }
        divider.isUserInteractionEnabled = false
        divider.isAccessibilityElement = false
        divider.translatesAutoresizingMaskIntoConstraints = false
        keyRows.addSubview(divider)

        let centerYConstraint = divider.centerYAnchor.constraint(
            equalTo: numberRow.bottomAnchor,
            constant: LayoutMetrics.portraitRowSpacing / 2
        )
        numberDividerCenterYConstraint = centerYConstraint
        NSLayoutConstraint.activate([
            divider.leadingAnchor.constraint(equalTo: keyRows.leadingAnchor),
            divider.trailingAnchor.constraint(equalTo: keyRows.trailingAnchor),
            divider.heightAnchor.constraint(equalToConstant: 1 / UIScreen.main.scale),
            centerYConstraint,
        ])
    }

    private func makeCandidateBar() -> UIView {
        let container = UIView()
        container.backgroundColor = .secondarySystemBackground
        container.layer.cornerRadius = 12
        container.layer.cornerCurve = .continuous
        container.layer.masksToBounds = true

        let icon = UIImage(named: "KeyboardIcon")?.withRenderingMode(.alwaysTemplate)
        let iconView = UIImageView(image: icon)
        iconView.contentMode = .scaleAspectFit
        iconView.tintColor = .label
        iconView.isAccessibilityElement = false
        iconView.translatesAutoresizingMaskIntoConstraints = false

        candidateStack.axis = .horizontal
        candidateStack.spacing = 8
        candidateStack.alignment = .center
        candidateStack.translatesAutoresizingMaskIntoConstraints = false

        let candidateStrip = HorizontalCandidateStripView(contentView: candidateStack)
        candidateStrip.translatesAutoresizingMaskIntoConstraints = false

        candidateMessageStack.axis = .horizontal
        candidateMessageStack.spacing = 8
        candidateMessageStack.alignment = .center
        candidateMessageStack.isHidden = true
        candidateMessageStack.translatesAutoresizingMaskIntoConstraints = false

        container.addSubview(iconView)
        gameEffect.translatesAutoresizingMaskIntoConstraints = false
        gameEffect.isHidden = true
        container.insertSubview(gameEffect, at: 0)
        container.addSubview(candidateStrip)
        container.addSubview(candidateMessageStack)
        // Only the reserved character area is tappable; never intercept candidate scrolling.
        let characterButton = UIButton(type: .custom)
        characterButton.translatesAutoresizingMaskIntoConstraints = false
        characterButton.accessibilityIdentifier = "game-character-theme-cycle"
        characterButton.accessibilityLabel = "ゲームのキャラクターを切り替え"
        characterButton.isHidden = true
        characterButton.addTarget(self, action: #selector(gameCharacterTapped), for: .touchUpInside)
        container.addSubview(characterButton)
        gameCharacterButton = characterButton
        candidateStripView = candidateStrip
        candidateIconView = iconView
        let iconWidth = iconView.widthAnchor.constraint(equalToConstant: 28)
        candidateIconWidthConstraint = iconWidth
        let stripTrailing = candidateStrip.trailingAnchor.constraint(equalTo: container.trailingAnchor, constant: -8)
        let messageTrailing = candidateMessageStack.trailingAnchor.constraint(lessThanOrEqualTo: container.trailingAnchor, constant: -8)
        candidateStripTrailingConstraint = stripTrailing
        candidateMessageTrailingConstraint = messageTrailing
        NSLayoutConstraint.activate([
            gameEffect.topAnchor.constraint(equalTo: container.topAnchor),
            gameEffect.bottomAnchor.constraint(equalTo: container.bottomAnchor),
            gameEffect.leadingAnchor.constraint(equalTo: container.leadingAnchor),
            gameEffect.trailingAnchor.constraint(equalTo: container.trailingAnchor),
            characterButton.leadingAnchor.constraint(equalTo: container.leadingAnchor),
            characterButton.trailingAnchor.constraint(equalTo: candidateStrip.leadingAnchor),
            characterButton.topAnchor.constraint(equalTo: container.topAnchor),
            characterButton.bottomAnchor.constraint(equalTo: container.bottomAnchor),
            iconView.leadingAnchor.constraint(equalTo: container.leadingAnchor, constant: 6),
            iconView.centerYAnchor.constraint(equalTo: container.centerYAnchor),
            iconWidth,
            iconView.heightAnchor.constraint(equalToConstant: 28),
            candidateStrip.topAnchor.constraint(equalTo: container.topAnchor),
            candidateStrip.leadingAnchor.constraint(equalTo: iconView.trailingAnchor, constant: 6),
            stripTrailing,
            candidateStrip.bottomAnchor.constraint(equalTo: container.bottomAnchor),
            candidateMessageStack.topAnchor.constraint(equalTo: container.topAnchor),
            candidateMessageStack.leadingAnchor.constraint(
                equalTo: iconView.trailingAnchor,
                constant: 6
            ),
            messageTrailing,
            candidateMessageStack.bottomAnchor.constraint(equalTo: container.bottomAnchor),
        ])
        return container
    }

    private func makeExpandedSymbolPanel() -> UIStackView {
        let rows = [
            ["@", "#", "$", "%", "&", "*", "(", ")"],
            ["_", "+", "=", "[", "]", "{", "}", "\\"],
            ["|", ":", ";", "\"", "'", "<", ">"],
        ].map { symbols in
            makeRow(symbols.map(makeSymbolButton))
        }
        let panel = UIStackView(arrangedSubviews: rows)
        panel.axis = .vertical
        panel.spacing = LayoutMetrics.keyHorizontalSpacing
        panel.distribution = .fillEqually
        panel.accessibilityIdentifier = "expanded-symbol-panel"
        return panel
    }

    private func makeLetterRow(_ letters: [String]) -> UIStackView {
        let buttons = letters.map(makeLetterButton)
        return makeRow(buttons)
    }

    private func makeNumberRow() -> UIStackView {
        makeRow(["1", "2", "3", "4", "5", "6", "7", "8", "9", "0"].map(makeNumberButton))
    }

    private func makeSecondRow() -> UIStackView {
        let letters = ["a", "s", "d", "f", "g", "h", "j", "k", "l"].map(makeLetterButton)
        return makeRow(letters + [makeSymbolButton("-")])
    }

    private func makeThirdRow() -> UIStackView {
        let shiftButton = makeSpecialButton(
            title: "⇧",
            accessibilityLabel: "Shift",
            action: #selector(shiftTapped),
            role: .shift
        )
        let deleteButton = makeSpecialButton(
            title: "⌫",
            accessibilityLabel: "削除",
            action: #selector(deleteTapped),
            role: .delete
        )
        configureDeleteButton(deleteButton)
        let letters = ["z", "x", "c", "v", "b", "n", "m"].map(makeLetterButton)
        let row = makeRow([shiftButton] + letters + [deleteButton])
        row.distribution = .fill

        guard let referenceLetter = letters.first else {
            return row
        }
        shiftButton.widthAnchor.constraint(equalTo: referenceLetter.widthAnchor).isActive = true
        for letterButton in letters.dropFirst() {
            letterButton.widthAnchor.constraint(equalTo: referenceLetter.widthAnchor).isActive = true
        }
        deleteButton.widthAnchor.constraint(
            equalTo: referenceLetter.widthAnchor,
            multiplier: 2
        ).isActive = true
        return row
    }

    private func makeSymbolRow() -> UIStackView {
        makeRow([",", ".", "/", "?", "!"].map(makeSymbolButton))
    }

    private func makeBottomRow() -> UIStackView {
        let symbolButton = makeSpecialButton(
            title: "記号",
            accessibilityLabel: "記号一覧",
            action: #selector(symbolToggleTapped),
            role: .symbolToggle
        )
        symbolButton.accessibilityIdentifier = "symbol-toggle"
        symbolButton.accessibilityValue = "非表示"
        symbolButton.accessibilityHint = "タップで記号一覧を開きます"
        symbolButton.titleLabel?.numberOfLines = 1
        symbolButton.titleLabel?.adjustsFontSizeToFitWidth = true
        symbolButton.titleLabel?.minimumScaleFactor = 0.65
        symbolToggleButton = symbolButton

        let spaceButton = makeSpecialButton(
            title: "空白",
            accessibilityLabel: "空白",
            action: #selector(spaceTapped),
            role: .space
        )
        registerKeyRepeat(for: spaceButton, kind: .space)
        let convertButton = makeSpecialButton(
            title: "変換",
            accessibilityLabel: "変換",
            action: #selector(convertTapped),
            role: .convert
        )
        let returnButton = makeSpecialButton(
            title: "改行",
            accessibilityLabel: "改行",
            action: #selector(returnTapped),
            role: .returnKey
        )
        self.convertButton = convertButton

        let nextKeyboardButton = makeSpecialButton(
            title: "",
            accessibilityLabel: "次のキーボード",
            action: #selector(nextKeyboardTapped),
            role: .nextKeyboard
        )
        nextKeyboardButton.configuration?.image = UIImage(systemName: "globe")
        nextKeyboardButton.accessibilityHint = "次のキーボードへ切り替えます"
        let buttons = [symbolButton, nextKeyboardButton, spaceButton, convertButton, returnButton]

        let row = makeRow(buttons)
        row.distribution = .fill
        nextKeyboardButton.widthAnchor.constraint(
            equalTo: returnButton.widthAnchor
        ).isActive = true
        symbolButton.widthAnchor.constraint(
            equalTo: returnButton.widthAnchor,
            multiplier: 1.35
        ).isActive = true
        normalSpaceWidthConstraint = spaceButton.widthAnchor.constraint(
            equalTo: returnButton.widthAnchor,
            multiplier: 2.65
        )
        selectedSpaceWidthConstraint = spaceButton.widthAnchor.constraint(
            equalTo: returnButton.widthAnchor,
            multiplier: 2.20
        )
        normalConvertWidthConstraint = convertButton.widthAnchor.constraint(
            equalTo: returnButton.widthAnchor
        )
        selectedConvertWidthConstraint = convertButton.widthAnchor.constraint(
            equalTo: returnButton.widthAnchor,
            multiplier: 1.45
        )
        normalSpaceWidthConstraint?.isActive = true
        normalConvertWidthConstraint?.isActive = true
        refreshConvertButton()
        return row
    }

    private func makeRow(_ buttons: [UIButton]) -> UIStackView {
        let row = UIStackView(arrangedSubviews: buttons)
        row.axis = .horizontal
        row.spacing = LayoutMetrics.keyHorizontalSpacing
        row.distribution = .fillEqually
        return row
    }

    private func makeLetterButton(_ letter: String) -> UIButton {
        let button = makeKeyButton(
            title: displayedLetter(letter),
            accessibilityLabel: letter.uppercased(),
            role: .letter
        )
        button.accessibilityIdentifier = letter
        button.addTarget(self, action: #selector(letterTapped), for: .touchUpInside)
        registerKeyRepeat(for: button, kind: .letter)
        letterButtons.append(button)
        return button
    }

    private func makeSymbolButton(_ symbol: String) -> UIButton {
        let button = makeKeyButton(
            title: symbol,
            accessibilityLabel: symbolAccessibilityLabel(symbol),
            role: .symbol
        )
        button.accessibilityIdentifier = symbol
        button.addTarget(self, action: #selector(symbolTapped), for: .touchUpInside)
        registerKeyRepeat(for: button, kind: .symbol)
        return button
    }

    private func makeNumberButton(_ number: String) -> UIButton {
        let button = makeKeyButton(
            title: number,
            accessibilityLabel: "数字 \(number)",
            role: .number
        )
        button.accessibilityIdentifier = number
        button.addTarget(self, action: #selector(numberTapped), for: .touchUpInside)
        registerKeyRepeat(for: button, kind: .number)
        return button
    }

    private func registerKeyRepeat(for button: UIButton, kind: RepeatableKeyKind) {
        repeatableKeyKinds[ObjectIdentifier(button)] = kind
        let gesture = UILongPressGestureRecognizer(
            target: self,
            action: #selector(repeatableKeyLongPressed)
        )
        gesture.minimumPressDuration = KeyRepeatMetrics.initialDelay
        gesture.allowableMovement = 20
        button.addGestureRecognizer(gesture)
    }

    private func configureDeleteButton(_ button: UIButton) {
        button.removeTarget(nil, action: nil, for: .allEvents)
        repeatableKeyKinds[ObjectIdentifier(button)] = .delete
        let gesture = UILongPressGestureRecognizer(
            target: self,
            action: #selector(deleteKeyPressed)
        )
        gesture.minimumPressDuration = 0
        gesture.allowableMovement = 20
        button.addGestureRecognizer(gesture)
    }

    @objc private func deleteKeyPressed(_ gesture: UILongPressGestureRecognizer) {
        guard let button = gesture.view as? UIButton else {
            stopKeyRepeat()
            return
        }
        switch gesture.state {
        case .began:
            stopKeyRepeat()
            repeatingButton = button
            animateKeyPress(button)
            playKeyClick(KeyClickSound.Role.delete.sound)
            if sharedSettings?.loadHapticFeedbackEnabled() ?? true {
                hapticFeedbackGenerator.prepare()
                hapticFeedbackGenerator.impactOccurred(intensity: 0.7)
            }
            deleteTapped()

            let timer = Timer(
                timeInterval: KeyRepeatMetrics.initialDelay,
                target: self,
                selector: #selector(deleteRepeatDelayElapsed),
                userInfo: nil,
                repeats: false
            )
            keyRepeatTimer = timer
            RunLoop.main.add(timer, forMode: .common)
        case .ended, .cancelled, .failed:
            stopKeyRepeat()
        default:
            break
        }
    }

    @objc private func deleteRepeatDelayElapsed() {
        guard let repeatingButton else {
            stopKeyRepeat()
            return
        }
        performRepeatAction(for: repeatingButton)
        let timer = Timer(
            timeInterval: KeyRepeatMetrics.interval,
            target: self,
            selector: #selector(keyRepeatTimerFired),
            userInfo: nil,
            repeats: true
        )
        keyRepeatTimer = timer
        RunLoop.main.add(timer, forMode: .common)
    }

    private func performRepeatAction(for button: UIButton) {
        guard let kind = repeatableKeyKinds[ObjectIdentifier(button)] else {
            stopKeyRepeat()
            return
        }
        playKeyClick((button as? SoundFeedbackButton)?.clickSound ?? .character)
        switch kind {
        case .letter:
            letterTapped(button)
        case .symbol:
            symbolTapped(button)
        case .number:
            numberTapped(button)
        case .delete:
            deleteTapped()
        case .space:
            spaceTapped()
        }
    }

    private func startKeyRepeat(for button: UIButton) {
        stopKeyRepeat()
        repeatingButton = button
        performRepeatAction(for: button)

        let timer = Timer(
            timeInterval: KeyRepeatMetrics.interval,
            target: self,
            selector: #selector(keyRepeatTimerFired),
            userInfo: nil,
            repeats: true
        )
        keyRepeatTimer = timer
        RunLoop.main.add(timer, forMode: .common)
    }

    private func stopKeyRepeat() {
        let buttonToRelease = repeatingButton
        keyRepeatTimer?.invalidate()
        keyRepeatTimer = nil
        repeatingButton = nil
        if let buttonToRelease {
            animateKeyRelease(buttonToRelease)
        }
    }

    @objc private func keyRepeatTimerFired() {
        guard let repeatingButton else {
            stopKeyRepeat()
            return
        }
        performRepeatAction(for: repeatingButton)
    }

    @objc private func repeatableKeyLongPressed(_ gesture: UILongPressGestureRecognizer) {
        guard let button = gesture.view as? UIButton else {
            stopKeyRepeat()
            return
        }
        switch gesture.state {
        case .began:
            animateKeyPress(button)
            startKeyRepeat(for: button)
        case .ended, .cancelled, .failed:
            stopKeyRepeat()
        default:
            break
        }
    }

    private func symbolAccessibilityLabel(_ symbol: String) -> String {
        switch symbol {
        case "!":
            "感嘆符"
        case "-":
            "ハイフン"
        default:
            "記号 \(symbol)"
        }
    }

    private func makeSpecialButton(
        title: String,
        accessibilityLabel: String,
        action: Selector,
        role: KeyClickSound.Role
    ) -> UIButton {
        let button = makeKeyButton(title: title, accessibilityLabel: accessibilityLabel, role: role)
        button.configuration?.baseBackgroundColor = .systemGray3
        button.addTarget(self, action: action, for: .touchUpInside)
        return button
    }

    private func makeKeyButton(
        title: String,
        accessibilityLabel: String,
        role: KeyClickSound.Role
    ) -> UIButton {
        var configuration = UIButton.Configuration.filled()
        configuration.title = title
        configuration.baseBackgroundColor = .systemBackground
        configuration.baseForegroundColor = .label
        configuration.cornerStyle = .medium
        configuration.contentInsets = NSDirectionalEdgeInsets(
            top: 4,
            leading: 2,
            bottom: 4,
            trailing: 2
        )

        let button = SoundFeedbackButton(configuration: configuration)
        button.clickSound = role.sound
        button.titleLabel?.font = .systemFont(ofSize: KeyPressAnimationMetrics.normalLabelFontSize)
        button.clipsToBounds = false
        button.accessibilityLabel = accessibilityLabel
        button.addTarget(self, action: #selector(keyTouchDown), for: .touchDown)
        button.addTarget(self, action: #selector(keyTouchEntered), for: .touchDragEnter)
        button.addTarget(
            self,
            action: #selector(keyTouchEnded),
            for: [.touchUpInside, .touchUpOutside, .touchDragExit]
        )
        button.addTarget(self, action: #selector(keyTouchCancelled), for: .touchCancel)
        return button
    }

    @objc private func keyTouchDown(_ sender: UIButton) {
        animateKeyPress(sender)
        playKeyClick((sender as? SoundFeedbackButton)?.clickSound ?? .character)
        if sharedSettings?.loadHapticFeedbackEnabled() ?? true {
            hapticFeedbackGenerator.prepare()
            hapticFeedbackGenerator.impactOccurred(intensity: 0.7)
        }
    }

    @objc private func keyTouchEntered(_ sender: UIButton) {
        animateKeyPress(sender)
    }

    @objc private func keyTouchEnded(_ sender: UIButton) {
        animateKeyRelease(sender)
    }

    @objc private func keyTouchCancelled(_ sender: UIButton) {
        guard repeatingButton !== sender else {
            return
        }
        animateKeyRelease(sender)
    }

    private func animateKeyPress(_ button: UIButton) {
        _ = advanceKeyAnimationGeneration(for: button)
        keyPressStartTimes[ObjectIdentifier(button)] = CACurrentMediaTime()
        button.layer.zPosition = 1
        let pressedLabel = showPressedLabel(for: button)
        let pressedTransform = keyTransform(
            for: button,
            scale: KeyPressAnimationMetrics.pressedScale
        )
        guard !UIAccessibility.isReduceMotionEnabled else {
            button.layer.removeAllAnimations()
            button.transform = pressedTransform
            pressedLabel.transform = .identity
            return
        }
        showKeyAfterglow(for: button)
        UIView.animate(
            withDuration: KeyPressAnimationMetrics.pressDuration,
            delay: 0,
            options: [.beginFromCurrentState, .allowUserInteraction, .curveEaseOut]
        ) {
            button.transform = pressedTransform
            pressedLabel.transform = .identity
        }
    }

    private func animateKeyRelease(_ button: UIButton) {
        fadeKeyAfterglow(for: button)
        let animationGeneration = advanceKeyAnimationGeneration(for: button)
        let buttonIdentifier = ObjectIdentifier(button)
        let elapsed = CACurrentMediaTime() - (keyPressStartTimes[buttonIdentifier] ?? 0)
        let remainingPressDuration = max(0, KeyPressAnimationMetrics.pressDuration - elapsed)
        if remainingPressDuration > 0 {
            DispatchQueue.main.asyncAfter(deadline: .now() + remainingPressDuration) { [weak self, weak button] in
                guard let self, let button,
                      self.keyAnimationGenerations[buttonIdentifier] == animationGeneration else {
                    return
                }
                self.performKeyRelease(
                    button,
                    animationGeneration: animationGeneration,
                    buttonIdentifier: buttonIdentifier
                )
            }
            return
        }
        performKeyRelease(
            button,
            animationGeneration: animationGeneration,
            buttonIdentifier: buttonIdentifier
        )
    }

    private func showKeyAfterglow(for button: UIButton) {
        let layer = button.layer
        layer.removeAnimation(forKey: "sumibi.afterglow")
        layer.shadowColor = UIColor.systemOrange
            .resolvedColor(with: traitCollection)
            .cgColor
        layer.shadowOffset = .zero
        layer.shadowRadius = KeyPressAnimationMetrics.afterglowRadius
        layer.shadowPath = UIBezierPath(
            roundedRect: button.bounds,
            cornerRadius: 8
        ).cgPath
        layer.shadowOpacity = KeyPressAnimationMetrics.afterglowOpacity
    }

    private func fadeKeyAfterglow(for button: UIButton) {
        let layer = button.layer
        let presentedOpacity = layer.presentation()?.shadowOpacity ?? 0
        guard layer.shadowOpacity > 0 || presentedOpacity > 0 else {
            return
        }
        let currentOpacity = layer.presentation()?.shadowOpacity ?? layer.shadowOpacity
        layer.shadowOpacity = 0
        let animation = CABasicAnimation(keyPath: "shadowOpacity")
        animation.fromValue = currentOpacity
        animation.toValue = 0
        animation.duration = KeyPressAnimationMetrics.afterglowFadeDuration
        animation.timingFunction = CAMediaTimingFunction(name: .easeOut)
        layer.add(animation, forKey: "sumibi.afterglow")
    }

    private func performKeyRelease(
        _ button: UIButton,
        animationGeneration: UInt,
        buttonIdentifier: ObjectIdentifier
    ) {
        keyPressStartTimes[buttonIdentifier] = nil
        let pressedLabel = pressedLabelOverlays[ObjectIdentifier(button)]
        let restingLabelTransform = pressedLabel.map { restingTransform(for: $0) } ?? .identity
        guard !UIAccessibility.isReduceMotionEnabled else {
            button.layer.removeAllAnimations()
            button.transform = .identity
            pressedLabel?.transform = restingLabelTransform
            hidePressedLabel(for: button)
            button.layer.zPosition = 0
            return
        }
        let settleTransform = keyTransform(
            for: button,
            scale: KeyPressAnimationMetrics.releaseSettleScale
        )
        let settleLabelTransform = restingLabelTransform.scaledBy(
            x: KeyPressAnimationMetrics.releaseSettleScale,
            y: KeyPressAnimationMetrics.releaseSettleScale
        )
        let releaseDuration = KeyPressAnimationMetrics.releaseApproachDuration
            + KeyPressAnimationMetrics.releaseSettleDuration
        let approachRatio = KeyPressAnimationMetrics.releaseApproachDuration / releaseDuration
        UIView.animateKeyframes(
            withDuration: releaseDuration,
            delay: 0,
            options: [.beginFromCurrentState, .allowUserInteraction, .calculationModeCubic]
        ) {
            UIView.addKeyframe(withRelativeStartTime: 0, relativeDuration: approachRatio) {
                button.transform = settleTransform
                pressedLabel?.transform = settleLabelTransform
            }
            UIView.addKeyframe(
                withRelativeStartTime: approachRatio,
                relativeDuration: 1 - approachRatio
            ) {
                button.transform = .identity
                pressedLabel?.transform = restingLabelTransform
            }
        } completion: { _ in
            guard self.keyAnimationGenerations[buttonIdentifier] == animationGeneration else {
                return
            }
            button.transform = .identity
            pressedLabel?.transform = restingLabelTransform
            self.hidePressedLabel(for: button)
            button.layer.zPosition = 0
        }
    }

    private func keyTransform(for button: UIButton, scale: CGFloat) -> CGAffineTransform {
        guard let superview = button.superview else {
            return CGAffineTransform(scaleX: scale, y: scale)
        }

        let centerInKeyboard = superview.convert(button.center, to: view)
        let expandedHalfWidth = button.bounds.width * scale / 2
        let leftOverflow = max(0, expandedHalfWidth - centerInKeyboard.x)
        let rightOverflow = max(0, centerInKeyboard.x + expandedHalfWidth - view.bounds.width)
        let horizontalOffset = leftOverflow - rightOverflow

        return CGAffineTransform(translationX: horizontalOffset, y: 0)
            .scaledBy(x: scale, y: scale)
    }

    @discardableResult
    private func advanceKeyAnimationGeneration(for button: UIButton) -> UInt {
        let identifier = ObjectIdentifier(button)
        let generation = (keyAnimationGenerations[identifier] ?? 0) &+ 1
        keyAnimationGenerations[identifier] = generation
        return generation
    }

    private func showPressedLabel(for button: UIButton) -> UILabel {
        let identifier = ObjectIdentifier(button)
        let label: UILabel
        if let existingLabel = pressedLabelOverlays[identifier] {
            label = existingLabel
        } else {
            label = UILabel()
            label.isUserInteractionEnabled = false
            label.textAlignment = .center
            label.textColor = .label
            label.adjustsFontSizeToFitWidth = false
            label.clipsToBounds = false
            label.alpha = 0
            label.layer.zPosition = 2
            button.addSubview(label)
            pressedLabelOverlays[identifier] = label
        }

        let title = button.configuration?.title ?? button.currentTitle ?? ""
        label.text = title
        let fontSize = pressedLabelFontSize(for: title)
        label.font = .systemFont(ofSize: fontSize)
        label.bounds = CGRect(
            x: 0,
            y: 0,
            width: max(button.bounds.width * 3, 180),
            height: max(button.bounds.height * 2, 100)
        )
        label.center = CGPoint(x: button.bounds.midX, y: button.bounds.midY)
        if label.alpha == 0 {
            label.transform = CGAffineTransform(
                scaleX: KeyPressAnimationMetrics.normalLabelFontSize / fontSize,
                y: KeyPressAnimationMetrics.normalLabelFontSize / fontSize
            )
            label.alpha = 1
        }
        button.titleLabel?.alpha = 0
        return label
    }

    private func hidePressedLabel(for button: UIButton) {
        pressedLabelOverlays[ObjectIdentifier(button)]?.alpha = 0
        button.titleLabel?.alpha = 1
    }

    private func restingTransform(for label: UILabel) -> CGAffineTransform {
        let fontSize = label.font.pointSize
        let scale = KeyPressAnimationMetrics.normalLabelFontSize / fontSize
        return CGAffineTransform(scaleX: scale, y: scale)
    }

    private func pressedLabelFontSize(for title: String) -> CGFloat {
        switch title.count {
        case 0...1:
            40
        case 2:
            34
        case 3...4:
            26
        default:
            22
        }
    }

    private func playKeyClick(_ sound: KeyClickSound) {
        keyClickSoundPlayer.play(
            sound,
            enabled: sharedSettings?.loadKeyClickSoundEnabled() ?? true,
            hasFullAccess: hasFullAccess
        )
    }

    private func displayedLetter(_ letter: String) -> String {
        isShifted ? letter.uppercased() : letter
    }

    private func refreshLetterTitles() {
        for button in letterButtons {
            guard let letter = button.accessibilityIdentifier else {
                continue
            }
            button.configuration?.title = displayedLetter(letter)
        }
    }

    private func clearCandidateBar() {
        for view in candidateStack.arrangedSubviews {
            candidateStack.removeArrangedSubview(view)
            view.removeFromSuperview()
        }
        for view in candidateMessageStack.arrangedSubviews {
            candidateMessageStack.removeArrangedSubview(view)
            view.removeFromSuperview()
        }
        candidateMessageStack.isHidden = true
        candidateStripView?.resetOffset()
        candidateStripView?.isHidden = false
    }

    private func showCandidateMessage(_ message: String, showsProgress: Bool = false) {
        clearCandidateBar()
        candidateStripView?.isHidden = true
        candidateMessageStack.isHidden = false

        if showsProgress {
            let indicator = UIActivityIndicatorView(style: .medium)
            indicator.startAnimating()
            candidateMessageStack.addArrangedSubview(indicator)
        }

        let label = CandidateStatusLabel()
        label.text = message
        label.hasGameBackground = isGameModeEnabled
        label.font = .systemFont(ofSize: 15)
        label.adjustsFontSizeToFitWidth = true
        label.minimumScaleFactor = 0.8
        candidateMessageStack.addArrangedSubview(label)
    }

    private func addCandidateAction(
        title: String,
        accessibilityLabel: String,
        action: Selector
    ) {
        let tintColor = UIColor.systemOrange.withAlphaComponent(0.16)
        let configuration = makeCandidateButtonConfiguration(
            title: title,
            tintColor: tintColor
        )

        let button = UIButton(configuration: configuration)
        if #available(iOS 27.0, *) {
            // Native glass buttons keep their content outside the backdrop.
        } else if #available(iOS 26.0, *) {
            installGlassSurface(
                in: button,
                tintColor: tintColor,
                interactive: false
            )
        }
        configureCandidateButtonSizing(button)
        button.accessibilityLabel = accessibilityLabel
        button.addTarget(self, action: action, for: .touchUpInside)
        if candidateMessageStack.isHidden {
            candidateStack.addArrangedSubview(button)
        } else {
            candidateMessageStack.addArrangedSubview(button)
        }
    }

    private func configureCandidateButtonSizing(_ button: UIButton) {
        button.setContentHuggingPriority(.required, for: .horizontal)
        button.setContentCompressionResistancePriority(.required, for: .horizontal)
    }

    private func showConverting() {
        showCandidateMessage("変換中…", showsProgress: true)
        addCandidateAction(
            title: "キャンセル",
            accessibilityLabel: "変換をキャンセル",
            action: #selector(cancelTapped)
        )
    }

    private func showError(_ message: String, retryable: Bool) {
        showCandidateMessage(message)
        if retryable {
            addCandidateAction(
                title: "再試行",
                accessibilityLabel: "変換を再試行",
                action: #selector(retryTapped)
            )
        }
    }

    private func showCandidates(animated: Bool = false) {
        guard let session = candidateSession else {
            showCandidateMessage("候補がありません")
            return
        }

        clearCandidateBar()
        if undoRecord != nil {
            addCandidateAction(
                title: "↶ Undo",
                accessibilityLabel: "変換を元に戻す",
                action: #selector(undoTapped)
            )
        }
        if let additionalCandidateErrorMessage {
            let label = UILabel()
            label.text = additionalCandidateErrorMessage
            label.textColor = .secondaryLabel
            label.font = .systemFont(ofSize: 13)
            candidateStack.addArrangedSubview(label)
        }
        if let candidateRouteMessage {
            let label = UILabel()
            label.text = candidateRouteMessage
            label.textColor = .secondaryLabel
            label.font = .systemFont(ofSize: 11)
            candidateStack.addArrangedSubview(label)
        }
        if !session.hasRequestedAdditionalCandidates {
            addCandidateAction(
                title: "さらに変換候補を取得",
                accessibilityLabel: "さらに変換候補を取得",
                action: #selector(additionalCandidatesTapped)
            )
        }
        var candidateButtons: [UIButton] = []
        for (index, option) in session.options.enumerated() {
            var title = option == session.original ? "原文" : option
            let usesSymbolFallback = session.dictionaryCandidates.contains(option)
                && option.unicodeScalars.count == 1
                && option.unicodeScalars.first?.properties.isEmoji == true
            if usesSymbolFallback {
                // Prefer the text glyph for symbol-dictionary entries (e.g. ✡).
                // Emoji fallback has a taller line box. This is display-only;
                // selection still inserts the unmodified session option.
                title += "\u{FE0E}"
            }
            let tintColor = option == session.current
                ? UIColor.systemOrange.withAlphaComponent(0.30)
                : UIColor.systemOrange.withAlphaComponent(0.14)
            var configuration = makeCandidateButtonConfiguration(
                title: title,
                tintColor: tintColor
            )
            if option != session.original {
                configuration.subtitle = session.dictionaryCandidates.contains(option) ? "辞書" : "LLM"
                configuration.titleAlignment = .center
                configuration.titlePadding = 0
                configuration.contentInsets.top = 1
                configuration.contentInsets.bottom = 1
                configuration.titleTextAttributesTransformer = UIConfigurationTextAttributesTransformer {
                    var attributes = $0
                    // Emoji-capable symbol fonts have a taller line box; keep
                    // their glyphs within the existing 40pt candidate bar.
                    attributes.font = .systemFont(ofSize: usesSymbolFallback ? 13 : 15)
                    return attributes
                }
                configuration.subtitleTextAttributesTransformer = UIConfigurationTextAttributesTransformer {
                    var attributes = $0
                    attributes.font = .systemFont(ofSize: 14, weight: .medium)
                    attributes.foregroundColor = .secondaryLabel
                    return attributes
                }
            }

            let button = UIButton(configuration: configuration)
            if #available(iOS 27.0, *) {
                // Native glass buttons keep their content outside the backdrop.
            } else if #available(iOS 26.0, *) {
                installGlassSurface(
                    in: button,
                    tintColor: tintColor,
                    interactive: true
                )
            }
            configureCandidateButtonSizing(button)
            button.tag = index
            button.accessibilityLabel = option == session.original
                ? "原文、\(option)"
                : "変換候補、\(option)、\(session.dictionaryCandidates.contains(option) ? "辞書" : "LLM")"
            button.isSelected = option == session.current
            button.addTarget(self, action: #selector(candidateTapped), for: .touchUpInside)
            candidateStack.addArrangedSubview(button)
            candidateButtons.append(button)
        }
        if animated {
            animateCandidateAppearance(candidateButtons)
        }
    }

    private func makeCandidateButtonConfiguration(
        title: String,
        tintColor: UIColor
    ) -> UIButton.Configuration {
        var configuration: UIButton.Configuration
        if #available(iOS 27.0, *) {
            configuration = .glass()
            configuration.baseBackgroundColor = tintColor
            configuration.contentInsets = NSDirectionalEdgeInsets(
                top: 7,
                leading: 13,
                bottom: 7,
                trailing: 13
            )
        } else if #available(iOS 26.0, *) {
            configuration = .plain()
            styleGlassButtonConfiguration(&configuration)
        } else {
            configuration = .gray()
        }
        configuration.title = title
        configuration.baseForegroundColor = .label
        configuration.cornerStyle = .capsule
        return configuration
    }

    private func styleGlassButtonConfiguration(_ configuration: inout UIButton.Configuration) {
        configuration.baseBackgroundColor = .clear
        configuration.background.backgroundColor = .clear
        configuration.background.visualEffect = nil
        configuration.background.strokeColor = nil
        configuration.background.strokeWidth = 0
        configuration.contentInsets = NSDirectionalEdgeInsets(
            top: 7,
            leading: 13,
            bottom: 7,
            trailing: 13
        )
    }

    @discardableResult
    private func installGlassSurface(
        in button: UIButton,
        tintColor: UIColor,
        interactive: Bool
    ) -> EmberGlassSurfaceView {
        let surface = EmberGlassSurfaceView(
            tintColor: tintColor,
            interactive: interactive
        )
        surface.translatesAutoresizingMaskIntoConstraints = false
        button.insertSubview(surface, at: 0)
        NSLayoutConstraint.activate([
            surface.topAnchor.constraint(equalTo: button.topAnchor),
            surface.leadingAnchor.constraint(equalTo: button.leadingAnchor),
            surface.trailingAnchor.constraint(equalTo: button.trailingAnchor),
            surface.bottomAnchor.constraint(equalTo: button.bottomAnchor),
        ])
        return surface
    }

    private func animateCandidateAppearance(_ buttons: [UIButton]) {
        guard #available(iOS 26.0, *), !UIAccessibility.isReduceMotionEnabled else {
            return
        }
        for (index, button) in buttons.enumerated() {
            button.alpha = 0.25
            button.transform = CGAffineTransform(translationX: -8, y: 0)
                .scaledBy(x: 0.84, y: 0.84)
            UIView.animate(
                withDuration: EmberGlassMetrics.candidateAppearanceDuration,
                delay: Double(index) * EmberGlassMetrics.candidateAppearanceDelay,
                usingSpringWithDamping: 0.72,
                initialSpringVelocity: 0.45,
                options: [.allowUserInteraction, .beginFromCurrentState]
            ) {
                button.alpha = 1
                button.transform = .identity
            }
        }
    }

    private func cancelConversionForEditing() {
        gameEffect.fadeRelease()
        conversionTask?.cancel()
        conversionTask = nil
        activeRequestID = nil
        pendingConversion = nil
        candidateSession = nil
        undoRecord = nil
        retrySnapshot = nil
        retrySelectedTextSnapshot = nil
        additionalCandidateErrorMessage = nil
        candidateRouteMessage = nil
        isEmberConversionActive = false
        stopCandidateBarShimmer()
        showCandidateMessage("入力中")
    }

    private func insertTrackedText(_ text: String) {
        cancelConversionForEditing()

        if compositionTracker.hasComposition,
           !compositionTracker.matches(
               documentContextBeforeInput: textDocumentProxy.documentContextBeforeInput
           ) {
            compositionTracker.reset()
        }

        textDocumentProxy.insertText(text)
        compositionTracker.append(text)
        refreshGamePreferences()
        if isGameModeEnabled, repeatingButton == nil {
            if gameDocumentIdentifier != textDocumentProxy.documentIdentifier {
                stopGameEnergyUpdates()
                gameEnergy.reset()
                gameDocumentIdentifier = textDocumentProxy.documentIdentifier
            }
            gameEffect.setCharge(gameEnergy.recordKeystroke(at: CACurrentMediaTime()))
            startGameEnergyUpdates()
        }
        refreshConvertButton()
    }

    private func refreshGamePreferences() {
        let enabled = sharedSettings?.loadKeyboardGameModeEnabled() ?? false
        let theme = sharedSettings?.loadKeyboardGameTheme() ?? .rpgDragon
        guard enabled != isGameModeEnabled || theme != gameTheme else { return }
        isGameModeEnabled = enabled
        gameTheme = theme
        stopGameEnergyUpdates()
        gameEnergy.reset()
        gameDocumentIdentifier = nil
        gameEffect.stop()
        switch theme {
        case .rpgDragon: gameEffect.setTheme(.dragon)
        case .spaceLaser: gameEffect.setTheme(.spaceship)
        case .persianCat: gameEffect.setTheme(.cat)
        case .rpgWizard: gameEffect.setTheme(.wizard)
        }
        gameEffect.isHidden = !enabled
        gameCelebrationOverlay.isHidden = !enabled || theme != .persianCat
        candidateIconView?.isHidden = enabled
        gameCharacterButton?.isHidden = !enabled
        gameCharacterButton?.isEnabled = enabled
        gameCharacterButton?.accessibilityValue = theme.displayName
        gameCharacterButton?.accessibilityHint = "タップすると\(theme.next.displayName)に切り替えます"
        // Keep the wizard's white circle clear of status text and candidate buttons.
        candidateIconWidthConstraint?.constant = enabled ? (theme == .rpgWizard ? 72 : 44) : 28
        // The large cat lives in a separate overlay; never unclip the glass candidates.
        updateKeyboardHeight()
        for case let label as CandidateStatusLabel in candidateMessageStack.arrangedSubviews {
            label.hasGameBackground = enabled
        }
        if enabled { stopCandidateBarShimmer() }
    }

    @objc private func gameCharacterTapped() {
        refreshGamePreferences()
        guard isGameModeEnabled, let sharedSettings else { return }
        sharedSettings.saveKeyboardGameTheme(gameTheme.next)
        // Clears only the old artwork/energy, not composition, candidates or the API request.
        refreshGamePreferences()
        UIAccessibility.post(notification: .announcement, argument: gameTheme.displayName)
    }

    private func beginGameConversionEffect() {
        refreshGamePreferences()
        guard isGameModeEnabled else { return }
        stopGameEnergyUpdates()
        if gameDocumentIdentifier != textDocumentProxy.documentIdentifier {
            gameEnergy.reset()
        }
        gameEffect.releaseEnergy(gameEnergy.consume(at: CACurrentMediaTime()))
    }

    private func startGameEnergyUpdates() {
        guard gameEnergyTimer == nil else { return }
        let timer = Timer(timeInterval: 1.0 / 30, repeats: true) { [weak self] timer in
            // This timer is installed exclusively on the main run loop below.
            let hasOwner = MainActor.assumeIsolated {
                guard let self else { return false }
                self.refreshGamePreferences()
                if self.isGameModeEnabled {
                    let level = self.gameEnergy.update(at: CACurrentMediaTime())
                    self.gameEffect.setCharge(level, pulsesCharacter: false)
                    if level == 0 { self.stopGameEnergyUpdates() }
                }
                return true
            }
            if !hasOwner { timer.invalidate() }
        }
        gameEnergyTimer = timer
        RunLoop.main.add(timer, forMode: .common)
    }

    private func stopGameEnergyUpdates() {
        gameEnergyTimer?.invalidate()
        gameEnergyTimer = nil
    }

    @objc private func gameReduceMotionChanged() {
        gameEffect.reduceMotionChanged()
    }

    private func refreshConvertButton() {
        let selectedText = textDocumentProxy.selectedText ?? ""
        let hasSelectedText = !selectedText.isEmpty
        let snapshot = compositionTracker.snapshot()
        let selectionIsValid = hasSelectedText && selectedText.count <= 512
        let isEnabled = (selectionIsValid || snapshot != nil) && activeRequestID == nil
        updateSelectedTextControls(label: ConversionKeyLabel(selection: selectedText))
        convertButton?.isEnabled = isEnabled
        convertButton?.alpha = isEnabled ? 1 : 0.45
        updateConvertButtonAppearance(
            hasSelectedText: hasSelectedText,
            compositionLength: isEnabled ? (snapshot?.source.count ?? 0) : 0
        )
        if hasSelectedText {
            convertButton?.accessibilityValue = selectionIsValid
                ? "選択中の\(selectedText.count)文字"
                : "選択範囲は512文字以内にしてください"
        } else {
            convertButton?.accessibilityValue = isEnabled
                ? "変換対象\(snapshot?.source.count ?? 0)文字"
                : "変換対象なし"
        }
    }

    private func updateSelectedTextControls(label: ConversionKeyLabel) {
        guard conversionKeyLabel != label else { return }
        let wasSelected = conversionKeyLabel != .normal
        conversionKeyLabel = label
        convertButton?.configuration?.title = label.rawValue
        convertButton?.accessibilityLabel = label.rawValue

        let isSelected = label != .normal
        guard wasSelected != isSelected else { return }
        normalSpaceWidthConstraint?.isActive = !isSelected
        normalConvertWidthConstraint?.isActive = !isSelected
        selectedSpaceWidthConstraint?.isActive = isSelected
        selectedConvertWidthConstraint?.isActive = isSelected
    }

    private func updateConvertButtonAppearance(
        hasSelectedText: Bool,
        compositionLength: Int
    ) {
        let emberLevel: Int
        if isEmberConversionActive {
            emberLevel = -3
        } else if hasSelectedText {
            emberLevel = -2
        } else {
            switch compositionLength {
            case 1...2:
                emberLevel = 1
            case 3...5:
                emberLevel = 2
            case 6...11:
                emberLevel = 3
            case 12...:
                emberLevel = 4
            default:
                emberLevel = 0
            }
        }
        guard convertButtonEmberLevel != emberLevel else {
            return
        }
        convertButtonEmberLevel = emberLevel

        let backgroundColor: UIColor
        let foregroundColor: UIColor
        switch emberLevel {
        case -3:
            backgroundColor = .systemOrange
            foregroundColor = .black
        case -2:
            backgroundColor = .systemBlue
            foregroundColor = .white
        case 1:
            backgroundColor = UIColor(red: 0.76, green: 0.29, blue: 0.02, alpha: 1)
            foregroundColor = .black
        case 2:
            backgroundColor = UIColor(red: 0.87, green: 0.37, blue: 0.01, alpha: 1)
            foregroundColor = .black
        case 3:
            backgroundColor = UIColor(red: 0.95, green: 0.43, blue: 0.00, alpha: 1)
            foregroundColor = .black
        case 4:
            backgroundColor = .systemOrange
            foregroundColor = .black
        default:
            backgroundColor = .systemGray3
            foregroundColor = .label
        }

        convertButton?.configuration?.baseBackgroundColor = backgroundColor
        convertButton?.configuration?.baseForegroundColor = foregroundColor
        convertButton?.tintAdjustmentMode = .normal
        convertButton?.tintColor = backgroundColor
        updateConvertButtonGlass(isActive: emberLevel == -3)
    }

    private func updateConvertButtonGlass(isActive: Bool) {
        guard let convertButton, var configuration = convertButton.configuration else {
            return
        }
        if isActive {
            if #available(iOS 26.0, *) {
                convertButton.tintColor = .systemOrange
                configuration.baseBackgroundColor = .clear
                configuration.background.backgroundColor = .clear
                configuration.background.visualEffect = nil
                configuration.background.strokeColor = nil
                configuration.background.strokeWidth = 0
                if convertButtonGlassSurface == nil {
                    convertButtonGlassSurface = installGlassSurface(
                        in: convertButton,
                        tintColor: UIColor.systemOrange.withAlphaComponent(0.42),
                        interactive: true
                    )
                }
            }
        } else {
            convertButtonGlassSurface?.removeFromSuperview()
            configuration.background.visualEffect = nil
            configuration.background.backgroundColor = nil
            configuration.background.strokeColor = nil
            configuration.background.strokeWidth = 0
        }
        convertButton.configuration = configuration
    }

    private func beginEmberConversionAnimation() {
        guard #available(iOS 26.0, *) else {
            isEmberConversionActive = false
            refreshConvertButton()
            return
        }
        isEmberConversionActive = true
        convertButtonEmberLevel = Int.min
        refreshConvertButton()
        startCandidateBarShimmer()
    }

    private func endEmberConversionAnimation(success: Bool) {
        if !success { gameEffect.fadeRelease() }
        isEmberConversionActive = false
        convertButtonEmberLevel = Int.min
        refreshConvertButton()
        if success {
            fadeOutCandidateBarShimmer()
        } else {
            stopCandidateBarShimmer()
        }
    }

    private func startCandidateBarShimmer() {
        guard #available(iOS 26.0, *),
              !isGameModeEnabled,
              !UIAccessibility.isReduceMotionEnabled,
              let candidateBar else {
            stopCandidateBarShimmer()
            return
        }
        stopCandidateBarShimmer()

        let shimmer = UIView(frame: .zero)
        shimmer.isUserInteractionEnabled = false
        shimmer.accessibilityElementsHidden = true
        let gradient = CAGradientLayer()
        gradient.colors = [
            UIColor.clear.cgColor,
            UIColor.systemOrange.withAlphaComponent(0.18).cgColor,
            UIColor.white.withAlphaComponent(0.52).cgColor,
            UIColor.systemOrange.withAlphaComponent(0.18).cgColor,
            UIColor.clear.cgColor,
        ]
        gradient.locations = [0, 0.28, 0.5, 0.72, 1]
        gradient.startPoint = CGPoint(x: 0, y: 0.5)
        gradient.endPoint = CGPoint(x: 1, y: 0.5)
        shimmer.layer.addSublayer(gradient)
        candidateBar.addSubview(shimmer)
        candidateBar.bringSubviewToFront(shimmer)
        if !candidateMessageStack.isHidden {
            candidateBar.bringSubviewToFront(candidateMessageStack)
        }
        candidateBarShimmerView = shimmer
        layoutCandidateBarShimmer()

        let travel = CABasicAnimation(keyPath: "transform.translation.x")
        travel.fromValue = -candidateBar.bounds.width * 0.75
        travel.toValue = candidateBar.bounds.width * 1.35
        travel.duration = EmberGlassMetrics.shimmerDuration
        travel.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)

        let fade = CAKeyframeAnimation(keyPath: "opacity")
        fade.values = [1, 1, 0]
        fade.keyTimes = [0, 0.76, 1]
        fade.timingFunctions = [
            CAMediaTimingFunction(name: .linear),
            CAMediaTimingFunction(name: .easeIn),
        ]

        let sweep = CAAnimationGroup()
        sweep.animations = [travel, fade]
        sweep.duration = EmberGlassMetrics.shimmerDuration
        sweep.repeatCount = .infinity
        gradient.add(sweep, forKey: "sumibi.ember-glass-shimmer")
    }

    private func fadeOutCandidateBarShimmer() {
        guard let shimmer = candidateBarShimmerView else {
            return
        }
        UIView.animate(
            withDuration: EmberGlassMetrics.shimmerFadeOutDuration,
            delay: 0,
            options: [.beginFromCurrentState, .allowUserInteraction, .curveEaseOut]
        ) {
            shimmer.alpha = 0
        } completion: { [weak self, weak shimmer] _ in
            guard self?.candidateBarShimmerView === shimmer else {
                return
            }
            self?.stopCandidateBarShimmer()
        }
    }

    private func layoutCandidateBarShimmer() {
        guard let candidateBar, let shimmer = candidateBarShimmerView else {
            return
        }
        let width = max(candidateBar.bounds.width * 0.48, 96)
        shimmer.frame = CGRect(x: 0, y: 0, width: width, height: candidateBar.bounds.height)
        shimmer.layer.sublayers?.first?.frame = shimmer.bounds
    }

    private func stopCandidateBarShimmer() {
        candidateBarShimmerView?.layer.sublayers?.forEach { $0.removeAllAnimations() }
        candidateBarShimmerView?.layer.removeAllAnimations()
        candidateBarShimmerView?.removeFromSuperview()
        candidateBarShimmerView = nil
    }

    private func replaceHostText(_ current: String, with replacement: String) {
        for _ in current {
            textDocumentProxy.deleteBackward()
        }
        textDocumentProxy.insertText(replacement)
    }

    private func finishConversion(
        _ response: ConversionResponse,
        snapshot: ConversionSnapshot,
        surroundingContext: String,
        requestID: UUID,
        dictionaryOnly: Bool = false
    ) {
        guard activeRequestID == requestID else {
            return
        }
        recordUsage(from: response)
        activeRequestID = nil
        conversionTask = nil

        let candidates = Array(
            response.candidates
                .filter { !$0.isEmpty }
                .reduce(into: [String]()) { unique, candidate in
                    if !unique.contains(candidate) {
                        unique.append(candidate)
                    }
                }
                .prefix(dictionaryOnly ? 10 : ConversionCandidateMode.primary.candidateCount)
        )
        guard let firstCandidate = candidates.first else {
            endEmberConversionAnimation(success: false)
            pendingConversion = nil
            showCandidateMessage("変換候補がありません")
            return
        }

        guard
            compositionTracker.revision == snapshot.revision,
            compositionTracker.matches(
                documentContextBeforeInput: textDocumentProxy.documentContextBeforeInput
            )
        else {
            endEmberConversionAnimation(success: false)
            compositionTracker.invalidate()
            pendingConversion = nil
            showCandidateMessage("入力内容が変更されたため置換しません")
            return
        }

        replaceHostText(snapshot.textToReplace, with: firstCandidate)
        var options = candidates
        if !options.contains(snapshot.source) {
            options.append(snapshot.source)
        }
        candidateSession = CandidateSession(
            original: snapshot.source,
            undoOriginal: snapshot.textToReplace,
            surroundingContext: surroundingContext,
            options: options,
            current: firstCandidate,
            hasRequestedAdditionalCandidates: dictionaryOnly,
            dictionaryCandidates: dictionaryOnly ? Set(candidates) : []
        )
        undoRecord = firstCandidate == snapshot.textToReplace
            ? nil
            : UndoRecord(original: snapshot.textToReplace, replacement: firstCandidate)
        retrySnapshot = nil
        additionalCandidateErrorMessage = nil
        pendingConversion = nil
        compositionTracker.reset()
        showCandidates(animated: true)
        endEmberConversionAnimation(success: true)
        playConversionCompletionFeedback()
    }

    private func failConversion(
        _ error: Error,
        snapshot: ConversionSnapshot,
        requestID: UUID
    ) {
        guard activeRequestID == requestID else {
            return
        }
        if let pccError = error as? PCCConversionError,
           case .emptyResponse = pccError,
           let localCandidates = localCandidatesAfterEmptyPCC(for: snapshot.source) {
            let contextBeforeInput = textDocumentProxy.documentContextBeforeInput ?? ""
            let surroundingContext = contextBeforeInput.hasSuffix(snapshot.textToReplace)
                ? String(contextBeforeInput.dropLast(snapshot.textToReplace.count))
                : ""
            finishConversion(
                ConversionResponse(candidates: localCandidates),
                snapshot: snapshot,
                surroundingContext: surroundingContext,
                requestID: requestID,
                dictionaryOnly: true
            )
            return
        }
        activeRequestID = nil
        conversionTask = nil
        pendingConversion = nil
        endEmberConversionAnimation(success: false)
        recordPCCLimitIfNeeded(for: error)
        let presentation = errorPresentation(for: error)
        retrySnapshot = presentation.retryable ? snapshot : nil
        showError(presentation.message, retryable: presentation.retryable)
    }

    private func recordPCCLimitIfNeeded(for error: Error) {
        if let error = error as? PCCConversionError {
            switch error {
            case .quotaReached, .fallbackFailed:
                sharedSettings?.recordPCCLimitReached()
            default:
                break
            }
        } else if #available(iOS 27.0, *),
                  let error = error as? PrivateCloudComputeLanguageModel.Error,
                  case .quotaLimitReached = error {
            sharedSettings?.recordPCCLimitReached()
        }
    }

    private func recordUsage(from response: ConversionResponse) {
        if response.usedPCCFallback,
           case .external(let provider) = response.backend {
            sharedSettings?.recordPCCLimitReached()
            candidateRouteMessage = "AppleのAI変換が上限に到達 → \(provider.displayName)で変換（API費用に注意）"
        } else if sharedSettings?.loadPCCPreferred() == true,
                  case .external(let provider) = response.backend {
            candidateRouteMessage = "AppleのAI変換を利用できず → \(provider.displayName)で変換（API費用に注意）"
        } else {
            candidateRouteMessage = nil
        }
        if response.backend == .privateCloudCompute {
            sharedSettings?.recordPCCConversion()
            return
        }
        guard let usage = response.usage else {
            return
        }
        let model = response.model
            ?? sharedSettings?.loadProviderConfiguration().model
            ?? ProviderConfiguration.defaultModel
        let provider: AIProvider
        if case .external(let usedProvider) = response.backend {
            provider = usedProvider
        } else {
            provider = sharedSettings?.loadProviderConfiguration().provider ?? .openAI
        }
        sharedSettings?.recordUsage(usage, model: model, provider: provider)
    }

    private func errorPresentation(for error: Error) -> (message: String, retryable: Bool) {
        if let error = error as? PCCConversionError {
            switch error {
            case .quotaReached(let resetDate):
                let restart = resetDate.map { "（\($0.formatted(date: .abbreviated, time: .shortened))頃に再開）" } ?? ""
                return ("AppleのAI変換は本日の上限に達しました\(restart)。利用できる代替AIがありません", false)
            case .deviceNotEligible:
                return (AppleAIAvailabilityCopy.shortIneligible, false)
            case .notReady:
                return (AppleAIAvailabilityCopy.shortNotReady, true)
            case .emptyResponse:
                return ("AppleのAI変換から有効な候補を取得できませんでした", true)
            case .fallbackFailed(let provider):
                return ("AppleのAI変換の上限後、\(provider.displayName)で変換できませんでした。API設定を確認してください", true)
            }
        }
        if #available(iOS 27.0, *),
           let pccError = error as? PrivateCloudComputeLanguageModel.Error {
            switch pccError {
            case .networkFailure:
                return ("AppleのAI変換に接続できません。通信状態を確認してください", true)
            case .serviceUnavailable:
                return ("AppleのAI変換を利用できません。後ほど再試行してください", true)
            case .quotaLimitReached:
                return ("AppleのAI変換は本日の上限に達しました", false)
            @unknown default:
                return ("AppleのAI変換に失敗しました", true)
            }
        }
        if let error = error as? OpenAICompatibleClientError {
            switch error {
            case .geminiAgeConfirmationRequired:
                return (GeminiAgeGate.requiredMessage, false)
            case .invalidEndpoint:
                return ("APIのURLが無効です", false)
            case .invalidResponse, .emptyResponse:
                return ("APIから有効な候補を取得できませんでした", true)
            case .invalidCredentials:
                return ("APIキーを確認してください", false)
            case .rateLimited:
                return ("利用回数の上限に達しました", true)
            case .serverError:
                return ("APIサーバーでエラーが発生しました", true)
            case .httpError:
                return ("APIリクエストに失敗しました", false)
            }
        }

        if let error = error as? URLError {
            switch error.code {
            case .timedOut:
                return ("変換がタイムアウトしました", true)
            case .notConnectedToInternet, .networkConnectionLost:
                return ("ネットワークに接続できません", true)
            case .cancelled:
                return ("変換をキャンセルしました", false)
            default:
                return ("通信エラーが発生しました", true)
            }
        }
        return ("変換に失敗しました", true)
    }

    private func makeConversionClient() -> (any ConversionClient)? {
        guard let store = sharedSettings else {
            return MockConversionClient()
        }
        guard hasFullAccess else {
            showCandidateMessage("ネットワーク変換にはフルアクセスが必要です")
            return nil
        }
        var pccUnavailableMessage: String?
        if store.loadPCCPreferred() {
            if #available(iOS 27.0, *) {
                let model = PrivateCloudComputeLanguageModel()
                switch model.availability {
                case .available:
                    return PCCFirstConversionClient(fallback: makePCCFallback(using: store))
                case .unavailable(.deviceNotEligible):
                    pccUnavailableMessage = AppleAIAvailabilityCopy.shortIneligible
                case .unavailable:
                    showCandidateMessage(AppleAIAvailabilityCopy.shortNotReady)
                    return nil
                }
            } else {
                pccUnavailableMessage = AppleAIAvailabilityCopy.shortOlderOS
            }
        }
        let configuration = store.loadProviderConfiguration()
        if let client = makeExternalClient(configuration, using: store) {
            return client
        }
        if store.loadPCCPreferred(), let fallback = makePCCFallback(using: store) {
            return fallback.client
        }
        if let endpoint = URL(string: configuration.endpoint), !store.canUseExternalAI(for: endpoint) {
            showCandidateMessage("GeminiはSumibiの設定で18歳以上の確認が必要です")
            return nil
        }
        showCandidateMessage(pccUnavailableMessage
            ?? "API設定・APIキー・送信同意を確認してください")
        return nil
    }

    private func makePCCFallback(
        using store: SharedSettingsStore
    ) -> (provider: AIProvider, client: any ConversionClient)? {
        let activeProvider = store.loadProviderConfiguration().provider
        for provider in PCCQuotaRouting.fallbackProviders(preferred: activeProvider) {
            let configuration = store.loadProviderConfiguration(for: provider)
            if let client = makeExternalClient(configuration, using: store) {
                return (provider, client)
            }
        }
        return nil
    }

    private func makeExternalClient(
        _ configuration: ProviderConfiguration,
        using store: SharedSettingsStore
    ) -> (any ConversionClient)? {
        guard let endpoint = URL(string: configuration.endpoint),
              endpoint.host != nil,
              !configuration.model.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
              store.canUseExternalAI(for: endpoint),
              store.hasAIDataSharingConsent(for: configuration.endpoint) else {
            return nil
        }
        let apiKey: String?
        do {
            apiKey = try APIKeyStore().load(for: configuration.endpoint)
        } catch {
            return nil
        }
        guard configuration.provider == .other || apiKey?.isEmpty == false else {
            return nil
        }
        return AttributedExternalConversionClient(
            provider: configuration.provider,
            client: OpenAICompatibleClient(configuration: OpenAICompatibleConfiguration(
                endpoint: endpoint,
                model: configuration.model,
                apiKey: apiKey
            ))
        )
    }

    private func setSymbolPanelExpanded(_ expanded: Bool, animated: Bool) {
        guard expanded != isSymbolPanelExpanded, let symbolPanel else {
            return
        }

        view.layoutIfNeeded()
        isCollapsingSymbolPanel = animated && !expanded
        isSymbolPanelExpanded = expanded
        symbolPanel.isUserInteractionEnabled = expanded
        symbolPanel.accessibilityElementsHidden = !expanded
        symbolToggleButton?.configuration?.title = expanded ? "記号[閉]" : "記号"
        symbolToggleButton?.titleLabel?.font = .systemFont(ofSize: expanded ? 14 : 20)
        symbolToggleButton?.accessibilityLabel = expanded
            ? "通常キーボードに戻る"
            : "記号一覧"
        symbolToggleButton?.accessibilityValue = expanded ? "表示中" : "非表示"
        symbolToggleButton?.accessibilityHint = "タップで\(expanded ? "閉じます" : "開きます")"
        updateKeyboardHeight()

        let updates = {
            symbolPanel.alpha = expanded ? 1 : 0
            self.view.layoutIfNeeded()
        }
        if animated {
            UIView.animate(
                withDuration: 0.2,
                delay: 0,
                options: [.beginFromCurrentState, .curveEaseInOut],
                animations: updates
            ) { [weak self] _ in
                guard let self, self.isSymbolPanelExpanded == expanded else {
                    return
                }
                if !expanded {
                    self.isCollapsingSymbolPanel = false
                    self.updateKeyboardHeight()
                    UIView.performWithoutAnimation {
                        self.view.layoutIfNeeded()
                    }
                }
                UIAccessibility.post(
                    notification: .layoutChanged,
                    argument: expanded ? symbolPanel : self.symbolToggleButton
                )
            }
        } else {
            isCollapsingSymbolPanel = false
            updates()
            UIAccessibility.post(
                notification: .layoutChanged,
                argument: expanded ? symbolPanel : symbolToggleButton
            )
        }
    }

    @objc private func symbolToggleTapped() {
        setSymbolPanelExpanded(!isSymbolPanelExpanded, animated: true)
    }

    @objc private func nextKeyboardTapped() {
        advanceToNextInputMode()
    }

    @objc private func letterTapped(_ sender: UIButton) {
        guard let letter = sender.accessibilityIdentifier else {
            return
        }
        insertTrackedText(displayedLetter(letter))

        if isShifted {
            isShifted = false
            refreshLetterTitles()
        }
    }

    @objc private func symbolTapped(_ sender: UIButton) {
        guard let symbol = sender.accessibilityIdentifier else {
            return
        }
        insertTrackedText(symbol)
    }

    @objc private func numberTapped(_ sender: UIButton) {
        guard let number = sender.accessibilityIdentifier else {
            return
        }
        insertTrackedText(number)
    }

    @objc private func shiftTapped() {
        isShifted.toggle()
        refreshLetterTitles()
    }

    @objc private func deleteTapped() {
        cancelConversionForEditing()
        if compositionTracker.matches(
            documentContextBeforeInput: textDocumentProxy.documentContextBeforeInput
        ) {
            compositionTracker.deleteLast()
        } else {
            compositionTracker.reset()
        }
        textDocumentProxy.deleteBackward()
        refreshConvertButton()
    }

    @objc private func spaceTapped() {
        insertTrackedText(" ")
    }

    @objc private func convertTapped() {
#if DEBUG
        if compositionTracker.snapshot()?.source == "pcctest" {
            testPrivateCloudComputeFromKeyboard()
            return
        }
#endif
        refreshGamePreferences()
        if let selectedSnapshot = selectedTextSnapshot() {
            guard selectedSnapshot.source.count <= 512 else {
                showCandidateMessage("選択範囲は512文字以内にしてください")
                refreshConvertButton()
                return
            }
            startSelectedTextConversion(selectedSnapshot)
            return
        }

        guard
            compositionTracker.matches(
                documentContextBeforeInput: textDocumentProxy.documentContextBeforeInput
            ),
            let snapshot = compositionTracker.snapshot()
        else {
            compositionTracker.invalidate()
            pendingConversion = nil
            refreshConvertButton()
            return
        }

        startConversion(snapshot)
    }

#if DEBUG
    private func testPrivateCloudComputeFromKeyboard() {
        guard #available(iOS 27.0, *) else {
            showCandidateMessage("PCCはiOS 27以降で利用できます")
            return
        }
        guard hasFullAccess else {
            showCandidateMessage("PCCテストにはフルアクセスが必要です")
            return
        }
        let model = PrivateCloudComputeLanguageModel()
        guard case .available = model.availability else {
            showCandidateMessage("PCCはこの端末で利用できません")
            return
        }
        pccProbeTask?.cancel()
        showCandidateMessage("PCC接続を確認中…", showsProgress: true)
        pccProbeTask = Task { [weak self] in
            do {
                let session = LanguageModelSession(model: model)
                let response = try await session.respond(to: "Reply with the single word READY.")
                guard !Task.isCancelled else { return }
                self?.showCandidateMessage(
                    response.content.isEmpty ? "PCCから空の応答" : "PCC接続成功: \(response.content)"
                )
            } catch is CancellationError {
                return
            } catch {
                self?.showCandidateMessage("PCC接続失敗: \(error.localizedDescription)")
            }
            self?.pccProbeTask = nil
        }
    }
#endif

    private func selectedTextSnapshot() -> SelectedTextSnapshot? {
        guard let selectedText = textDocumentProxy.selectedText, !selectedText.isEmpty else {
            return nil
        }
        return SelectedTextSnapshot(
            source: selectedText,
            contextBefore: textDocumentProxy.documentContextBeforeInput ?? "",
            contextAfter: textDocumentProxy.documentContextAfterInput ?? "",
            documentIdentifier: textDocumentProxy.documentIdentifier
        )
    }

    private func selectedTextMatches(_ snapshot: SelectedTextSnapshot) -> Bool {
        textDocumentProxy.documentIdentifier == snapshot.documentIdentifier
            && textDocumentProxy.selectedText == snapshot.source
            && (textDocumentProxy.documentContextBeforeInput ?? "") == snapshot.contextBefore
            && (textDocumentProxy.documentContextAfterInput ?? "") == snapshot.contextAfter
    }

    private func startSelectedTextConversion(_ snapshot: SelectedTextSnapshot) {
        pendingConversion = nil
        retrySnapshot = nil
        retrySelectedTextSnapshot = nil
        additionalCandidateErrorMessage = nil
        undoRecord = nil
        guard let conversionClient = makeConversionClient() else {
            refreshConvertButton()
            return
        }
        let requestID = UUID()
        activeRequestID = requestID
        showConverting()
        beginGameConversionEffect()
        beginEmberConversionAnimation()

        let request = ConversionRequest(
            source: snapshot.source,
            surroundingContext: snapshot.contextBefore,
            userDictionary: sharedSettings?.loadUserDictionary() ?? "",
            customSystemPrompt: sharedSettings?.loadCustomSystemPrompt() ?? ""
        )
        conversionTask = Task { [weak self, conversionClient] in
            do {
                let response = try await conversionClient.convert(request)
                self?.finishSelectedTextConversion(
                    response,
                    snapshot: snapshot,
                    requestID: requestID
                )
            } catch is CancellationError {
                return
            } catch {
                self?.failSelectedTextConversion(
                    error,
                    snapshot: snapshot,
                    requestID: requestID
                )
            }
        }
    }

    private func finishSelectedTextConversion(
        _ response: ConversionResponse,
        snapshot: SelectedTextSnapshot,
        requestID: UUID,
        dictionaryOnly: Bool = false
    ) {
        guard activeRequestID == requestID else {
            return
        }
        recordUsage(from: response)
        activeRequestID = nil
        conversionTask = nil

        let candidates = Array(
            response.candidates
                .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
                .filter { !$0.isEmpty }
                .reduce(into: [String]()) { unique, candidate in
                    if !unique.contains(candidate) {
                        unique.append(candidate)
                    }
                }
                .prefix(dictionaryOnly ? 10 : ConversionCandidateMode.primary.candidateCount)
        )
        guard let firstCandidate = candidates.first else {
            endEmberConversionAnimation(success: false)
            showCandidateMessage("変換候補がありません")
            return
        }
        guard selectedTextMatches(snapshot) else {
            endEmberConversionAnimation(success: false)
            showCandidateMessage("選択範囲が変更されたため置換しません")
            return
        }

        textDocumentProxy.insertText(firstCandidate)
        var options = candidates
        if !options.contains(snapshot.source) {
            options.append(snapshot.source)
        }
        candidateSession = CandidateSession(
            original: snapshot.source,
            undoOriginal: snapshot.source,
            surroundingContext: snapshot.contextBefore,
            options: options,
            current: firstCandidate,
            hasRequestedAdditionalCandidates: dictionaryOnly,
            dictionaryCandidates: dictionaryOnly ? Set(candidates) : []
        )
        undoRecord = firstCandidate == snapshot.source
            ? nil
            : UndoRecord(original: snapshot.source, replacement: firstCandidate)
        retrySelectedTextSnapshot = nil
        compositionTracker.reset()
        showCandidates(animated: true)
        endEmberConversionAnimation(success: true)
        playConversionCompletionFeedback()
    }

    private func failSelectedTextConversion(
        _ error: Error,
        snapshot: SelectedTextSnapshot,
        requestID: UUID
    ) {
        guard activeRequestID == requestID else {
            return
        }
        if let pccError = error as? PCCConversionError,
           case .emptyResponse = pccError,
           let localCandidates = localCandidatesAfterEmptyPCC(for: snapshot.source) {
            finishSelectedTextConversion(
                ConversionResponse(candidates: localCandidates),
                snapshot: snapshot,
                requestID: requestID,
                dictionaryOnly: true
            )
            return
        }
        activeRequestID = nil
        conversionTask = nil
        endEmberConversionAnimation(success: false)
        recordPCCLimitIfNeeded(for: error)
        let presentation = errorPresentation(for: error)
        retrySelectedTextSnapshot = presentation.retryable ? snapshot : nil
        showError(presentation.message, retryable: presentation.retryable)
    }

    private func localCandidatesAfterEmptyPCC(for source: String) -> [String]? {
        let candidates = Self.supplementalDictionary.candidates(
            for: source, llmCandidates: [], excluding: [source], maximumAdded: 10
        )
        return candidates.isEmpty ? nil : candidates
    }

    private func startConversion(_ snapshot: ConversionSnapshot) {
        pendingConversion = snapshot
        retrySnapshot = nil
        retrySelectedTextSnapshot = nil
        additionalCandidateErrorMessage = nil
        undoRecord = nil
        guard let conversionClient = makeConversionClient() else {
            pendingConversion = nil
            refreshConvertButton()
            return
        }
        let requestID = UUID()
        activeRequestID = requestID
        showConverting()
        beginGameConversionEffect()
        beginEmberConversionAnimation()

        let contextBeforeInput = textDocumentProxy.documentContextBeforeInput ?? ""
        let surroundingContext = contextBeforeInput.hasSuffix(snapshot.textToReplace)
            ? String(contextBeforeInput.dropLast(snapshot.textToReplace.count))
            : ""
        let request = ConversionRequest(
            source: snapshot.source,
            surroundingContext: surroundingContext,
            userDictionary: sharedSettings?.loadUserDictionary() ?? "",
            customSystemPrompt: sharedSettings?.loadCustomSystemPrompt() ?? ""
        )
        conversionTask = Task { [weak self, conversionClient] in
            do {
                let response = try await conversionClient.convert(request)
                guard let self else {
                    return
                }
                self.finishConversion(
                    response,
                    snapshot: snapshot,
                    surroundingContext: surroundingContext,
                    requestID: requestID
                )
            } catch is CancellationError {
                return
            } catch {
                self?.failConversion(error, snapshot: snapshot, requestID: requestID)
            }
        }
    }

    @objc private func additionalCandidatesTapped() {
        guard
            activeRequestID == nil,
            var session = candidateSession,
            !session.hasRequestedAdditionalCandidates
        else {
            return
        }

        let expectedSuffix = String(session.current.suffix(32))
        guard
            !expectedSuffix.isEmpty,
            textDocumentProxy.documentContextBeforeInput?.hasSuffix(expectedSuffix) == true
        else {
            candidateSession = nil
            undoRecord = nil
            showCandidateMessage("入力内容が変更されたため追加候補を取得できません")
            return
        }
        guard let conversionClient = makeConversionClient() else {
            return
        }

        session.hasRequestedAdditionalCandidates = true
        candidateSession = session
        additionalCandidateErrorMessage = nil
        let requestID = UUID()
        activeRequestID = requestID
        showCandidateMessage("追加候補を取得中…", showsProgress: true)
        beginEmberConversionAnimation()

        let request = ConversionRequest(
            source: session.original,
            surroundingContext: session.surroundingContext,
            mode: .additional,
            currentConversion: session.current,
            userDictionary: sharedSettings?.loadUserDictionary() ?? "",
            customSystemPrompt: sharedSettings?.loadCustomSystemPrompt() ?? ""
        )
        conversionTask = Task { [weak self, conversionClient] in
            do {
                let response = try await conversionClient.convert(request)
                self?.finishAdditionalCandidates(response, requestID: requestID)
            } catch is CancellationError {
                return
            } catch {
                self?.failAdditionalCandidates(error, requestID: requestID)
            }
        }
    }

    private func finishAdditionalCandidates(
        _ response: ConversionResponse,
        requestID: UUID
    ) {
        guard activeRequestID == requestID else {
            return
        }
        recordUsage(from: response)
        activeRequestID = nil
        conversionTask = nil

        guard var session = candidateSession else {
            endEmberConversionAnimation(success: false)
            return
        }
        let expectedSuffix = String(session.current.suffix(32))
        guard
            !expectedSuffix.isEmpty,
            textDocumentProxy.documentContextBeforeInput?.hasSuffix(expectedSuffix) == true
        else {
            endEmberConversionAnimation(success: false)
            candidateSession = nil
            undoRecord = nil
            showCandidateMessage("入力内容が変更されたため追加候補を表示しません")
            return
        }

        let combined = AdditionalCandidateList(
            original: session.original,
            current: session.current,
            existingOptions: session.options,
            existingDictionaryCandidates: session.dictionaryCandidates,
            llmCandidates: response.candidates,
            dictionary: Self.supplementalDictionary,
            maximumLLMCount: ConversionCandidateMode.additional.candidateCount
        )
        guard combined.options.contains(where: { $0 != session.current && $0 != session.original }) else {
            endEmberConversionAnimation(success: false)
            additionalCandidateErrorMessage = "追加候補を取得できませんでした"
            showCandidates()
            return
        }

        session.options = combined.options
        session.dictionaryCandidates = combined.dictionaryCandidates
        candidateSession = session
        additionalCandidateErrorMessage = nil
        showCandidates(animated: true)
        endEmberConversionAnimation(success: true)
        playConversionCompletionFeedback()
    }

    private func playConversionCompletionFeedback() {
        guard sharedSettings?.loadConversionCompletionHapticEnabled() ?? true else {
            return
        }
        conversionCompletionFeedbackGenerator.prepare()
        conversionCompletionFeedbackGenerator.impactOccurred(intensity: 0.75)
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.12) { [weak self] in
            guard
                let self,
                self.sharedSettings?.loadConversionCompletionHapticEnabled() ?? true
            else {
                return
            }
            self.conversionCompletionFeedbackGenerator.prepare()
            self.conversionCompletionFeedbackGenerator.impactOccurred(intensity: 0.75)
        }
    }

    private func failAdditionalCandidates(_ error: Error, requestID: UUID) {
        guard activeRequestID == requestID else {
            return
        }
        activeRequestID = nil
        conversionTask = nil
        endEmberConversionAnimation(success: false)
        recordPCCLimitIfNeeded(for: error)
        let presentation = errorPresentation(for: error)
        additionalCandidateErrorMessage = presentation.message
        showCandidates()
    }

    @objc private func cancelTapped() {
        gameEffect.fadeRelease()
        guard activeRequestID != nil else {
            return
        }
        conversionTask?.cancel()
        conversionTask = nil
        activeRequestID = nil
        pendingConversion = nil
        retrySnapshot = nil
        retrySelectedTextSnapshot = nil
        endEmberConversionAnimation(success: false)
        showCandidateMessage("変換をキャンセルしました")
    }

    @objc private func retryTapped() {
        if let snapshot = retrySelectedTextSnapshot {
            guard selectedTextMatches(snapshot) else {
                retrySelectedTextSnapshot = nil
                showCandidateMessage("選択範囲が変更されたため再試行できません")
                return
            }
            startSelectedTextConversion(snapshot)
            return
        }
        guard
            let snapshot = retrySnapshot,
            compositionTracker.revision == snapshot.revision,
            compositionTracker.matches(
                documentContextBeforeInput: textDocumentProxy.documentContextBeforeInput
            )
        else {
            retrySnapshot = nil
            showCandidateMessage("入力内容が変更されたため再試行できません")
            return
        }
        startConversion(snapshot)
    }

    @objc private func undoTapped() {
        guard let undoRecord else {
            return
        }
        let expectedSuffix = String(undoRecord.replacement.suffix(32))
        guard
            !expectedSuffix.isEmpty,
            textDocumentProxy.documentContextBeforeInput?.hasSuffix(expectedSuffix) == true
        else {
            self.undoRecord = nil
            candidateSession = nil
            showCandidateMessage("入力内容が変更されたため元に戻せません")
            return
        }

        replaceHostText(undoRecord.replacement, with: undoRecord.original)
        compositionTracker.reset()
        compositionTracker.append(undoRecord.original)
        self.undoRecord = nil
        candidateSession = nil
        showCandidateMessage("原文を復元しました")
        refreshConvertButton()
    }

    @objc private func candidateTapped(_ sender: UIButton) {
        guard !isCandidateSelectionAnimating else {
            return
        }
        guard
            let session = candidateSession,
            session.options.indices.contains(sender.tag)
        else {
            return
        }

        let expectedSuffix = String(session.current.suffix(32))
        guard
            !expectedSuffix.isEmpty,
            textDocumentProxy.documentContextBeforeInput?.hasSuffix(expectedSuffix) == true
        else {
            candidateSession = nil
            undoRecord = nil
            showCandidateMessage("入力内容が変更されたため置換しません")
            return
        }

        let selectedIndex = sender.tag
        guard !UIAccessibility.isReduceMotionEnabled else {
            applyCandidateSelection(at: selectedIndex)
            return
        }

        isCandidateSelectionAnimating = true
        sender.isUserInteractionEnabled = false
        sender.layer.zPosition = 1
        UIView.animateKeyframes(
            withDuration: 0.28,
            delay: 0,
            options: [.allowUserInteraction, .calculationModeCubic]
        ) {
            UIView.addKeyframe(withRelativeStartTime: 0, relativeDuration: 0.40) {
                sender.transform = CGAffineTransform(translationX: 0, y: -4)
                    .scaledBy(x: 1.22, y: 1.22)
            }
            UIView.addKeyframe(withRelativeStartTime: 0.40, relativeDuration: 0.25) {
                sender.transform = CGAffineTransform(translationX: 0, y: 1)
                    .scaledBy(x: 0.94, y: 0.94)
            }
            UIView.addKeyframe(withRelativeStartTime: 0.65, relativeDuration: 0.20) {
                sender.transform = CGAffineTransform(translationX: 0, y: -1)
                    .scaledBy(x: 1.04, y: 1.04)
            }
            UIView.addKeyframe(withRelativeStartTime: 0.85, relativeDuration: 0.15) {
                sender.transform = .identity
            }
        } completion: { _ in
            sender.transform = .identity
            sender.layer.zPosition = 0
            sender.isUserInteractionEnabled = true
            self.isCandidateSelectionAnimating = false
            self.applyCandidateSelection(at: selectedIndex)
        }
    }

    private func applyCandidateSelection(at index: Int) {
        guard
            var session = candidateSession,
            session.options.indices.contains(index)
        else {
            return
        }

        let expectedSuffix = String(session.current.suffix(32))
        guard
            !expectedSuffix.isEmpty,
            textDocumentProxy.documentContextBeforeInput?.hasSuffix(expectedSuffix) == true
        else {
            candidateSession = nil
            undoRecord = nil
            showCandidateMessage("入力内容が変更されたため置換しません")
            return
        }

        let replacement = session.options[index]
        guard replacement != session.current else {
            return
        }
        replaceHostText(session.current, with: replacement)
        session.current = replacement
        candidateSession = session
        undoRecord = replacement == session.undoOriginal
            ? nil
            : UndoRecord(original: session.undoOriginal, replacement: replacement)
        showCandidates()
    }

    @objc private func returnTapped() {
        cancelConversionForEditing()
        textDocumentProxy.insertText("\n")
        compositionTracker.reset()
        refreshConvertButton()
    }
}
