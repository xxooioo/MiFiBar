import AppKit
import Carbon
import SwiftUI

// MARK: - ASCII / Roman Input Source Guard (Carbon HIToolbox)

@MainActor
protocol AsciiCapableTextField: NSTextField {
    func applyAsciiInputRestrictions()
}

extension AsciiCapableTextField {
    var isCurrentlyFocusedInWindow: Bool {
        guard let win = window, win.isVisible, let responder = win.firstResponder else {
            return false
        }
        if responder === self {
            return true
        }
        if let editor = currentEditor(), responder === editor {
            return true
        }
        if let textView = responder as? NSTextView, textView.delegate === self {
            return true
        }
        return false
    }
}

/// Temporarily switches non-ASCII IMEs (such as macOS Pinyin `com.apple.inputmethod.SCIM.ITABC`,
/// which intercepts `.` into `。` inside `.accessory` `NSPopover` fields) to the user's ASCII-capable
/// keyboard layout while an `AsciiInputField` has focus, and cleanly restores the user's original
/// IME on focus-out, popover close, app deactivation, or app termination.
@MainActor
final class AsciiInputSourceGuard: NSObject {
    static let shared = AsciiInputSourceGuard()

    private var savedNonAsciiSource: TISInputSource?
    private let trackedFields = NSHashTable<NSTextField>.weakObjects()
    private let observedWindows = NSHashTable<NSWindow>.weakObjects()
    private var windowObservations: [ObjectIdentifier: NSKeyValueObservation] = [:]
    private var leaveCheckScheduled = false

    private override init() {
        super.init()
        let nc = NotificationCenter.default
        nc.addObserver(
            self,
            selector: #selector(handleAppDidResignActive(_:)),
            name: NSApplication.didResignActiveNotification,
            object: nil
        )
        nc.addObserver(
            self,
            selector: #selector(handleAppDidBecomeActive(_:)),
            name: NSApplication.didBecomeActiveNotification,
            object: nil
        )
        nc.addObserver(
            self,
            selector: #selector(handleAppWillTerminate(_:)),
            name: NSApplication.willTerminateNotification,
            object: nil
        )
        nc.addObserver(
            self,
            selector: #selector(handleWindowWillClose(_:)),
            name: NSWindow.willCloseNotification,
            object: nil
        )
    }

    func registerField(_ field: NSTextField) {
        trackedFields.add(field)
        if let window = field.window {
            observeWindowIfNeeded(window)
        }
    }

    func enterAsciiField() {
        guard let currentSource = TISCopyCurrentKeyboardInputSource()?.takeRetainedValue() else {
            return
        }
        if !Self.isInputSourceASCIICapable(currentSource) {
            if savedNonAsciiSource == nil {
                savedNonAsciiSource = currentSource
            }
            if let asciiSource = TISCopyCurrentASCIICapableKeyboardInputSource()?.takeRetainedValue()
                ?? TISCopyCurrentASCIICapableKeyboardLayoutInputSource()?.takeRetainedValue() {
                _ = TISSelectInputSource(asciiSource)
            }
        }
    }

    func leaveAsciiField() {
        guard savedNonAsciiSource != nil, !leaveCheckScheduled else { return }
        leaveCheckScheduled = true
        DispatchQueue.main.async { [weak self] in
            guard let self else { return }
            self.leaveCheckScheduled = false
            if !self.isAnyAsciiFieldFirstResponder() {
                self.restoreImmediately()
            }
        }
    }

    func restoreImmediately() {
        guard let saved = savedNonAsciiSource else { return }
        savedNonAsciiSource = nil
        _ = TISSelectInputSource(saved)
    }

    func restoreImmediatelyIfNeeded() {
        restoreImmediately()
    }

    func isAnyAsciiFieldFirstResponder() -> Bool {
        for field in trackedFields.allObjects {
            if let asciiField = field as? AsciiCapableTextField,
               asciiField.isCurrentlyFocusedInWindow {
                return true
            }
        }
        for window in NSApp.windows where window.isVisible {
            if window.firstResponder is AsciiCapableTextField {
                return true
            }
            if let textView = window.firstResponder as? NSTextView,
               textView.delegate is AsciiCapableTextField {
                return true
            }
        }
        return false
    }

    private func observeWindowIfNeeded(_ window: NSWindow) {
        guard !observedWindows.contains(window) else { return }
        observedWindows.add(window)
        let key = ObjectIdentifier(window)
        windowObservations[key] = window.observe(\.firstResponder, options: [.old, .new]) { [weak self] _, _ in
            DispatchQueue.main.async { [weak self] in
                self?.reconcileWindowFocus()
            }
        }
    }

    private func reconcileWindowFocus() {
        if isAnyAsciiFieldFirstResponder() {
            for field in trackedFields.allObjects {
                if let asciiField = field as? AsciiCapableTextField,
                   asciiField.isCurrentlyFocusedInWindow {
                    asciiField.applyAsciiInputRestrictions()
                }
            }
            enterAsciiField()
        } else {
            // Clear Roman-only locale lock unconditionally on shared window field editors so CJK TextFields (e.g. device rename) never inherit Roman restrictions.
            let candidateWindows = Set(observedWindows.allObjects + NSApp.windows)
            for window in candidateWindows {
                if let sharedEditor = window.fieldEditor(false, for: nil) as? NSTextView {
                    if sharedEditor.allowedInputSourceLocales != nil {
                        sharedEditor.allowedInputSourceLocales = nil
                    }
                    sharedEditor.inputContext?.allowedInputSourceLocales = nil
                }
                if let textView = window.firstResponder as? NSTextView,
                   !(textView.delegate is AsciiCapableTextField) {
                    if textView.allowedInputSourceLocales != nil {
                        textView.allowedInputSourceLocales = nil
                    }
                    textView.inputContext?.allowedInputSourceLocales = nil
                }
            }
            if savedNonAsciiSource != nil {
                restoreImmediately()
            }
        }
    }

    @objc private func handleAppDidResignActive(_ notification: Notification) {
        restoreImmediately()
    }

    @objc private func handleAppDidBecomeActive(_ notification: Notification) {
        if isAnyAsciiFieldFirstResponder() {
            enterAsciiField()
        }
    }

    @objc private func handleAppWillTerminate(_ notification: Notification) {
        restoreImmediately()
    }

    @objc private func handleWindowWillClose(_ notification: Notification) {
        guard let window = notification.object as? NSWindow else { return }
        windowObservations.removeValue(forKey: ObjectIdentifier(window))
        leaveAsciiField()
    }

    private static func isInputSourceASCIICapable(_ source: TISInputSource) -> Bool {
        guard let rawPtr = TISGetInputSourceProperty(source, kTISPropertyInputSourceIsASCIICapable) else {
            return false
        }
        let cfBool = Unmanaged<CFBoolean>.fromOpaque(rawPtr).takeUnretainedValue()
        return CFBooleanGetValue(cfBool)
    }
}

// MARK: - Roman / ASCII AppKit Field Subclasses & SwiftUI Wrapper

@MainActor
final class RomanTextField: NSTextField, AsciiCapableTextField {
    override func becomeFirstResponder() -> Bool {
        AsciiInputSourceGuard.shared.registerField(self)
        AsciiInputSourceGuard.shared.enterAsciiField()
        let accepted = super.becomeFirstResponder()
        if accepted {
            applyAsciiInputRestrictions()
            AsciiInputSourceGuard.shared.enterAsciiField()
        } else {
            AsciiInputSourceGuard.shared.leaveAsciiField()
        }
        return accepted
    }

    override func mouseDown(with event: NSEvent) {
        AsciiInputSourceGuard.shared.registerField(self)
        AsciiInputSourceGuard.shared.enterAsciiField()
        applyAsciiInputRestrictions()
        super.mouseDown(with: event)
        applyAsciiInputRestrictions()
        if isCurrentlyFocusedInWindow {
            AsciiInputSourceGuard.shared.enterAsciiField()
        } else {
            AsciiInputSourceGuard.shared.leaveAsciiField()
        }
    }

    override func textDidBeginEditing(_ notification: Notification) {
        super.textDidBeginEditing(notification)
        applyAsciiInputRestrictions()
        AsciiInputSourceGuard.shared.enterAsciiField()
    }

    override func resignFirstResponder() -> Bool {
        releaseEditorInputRestrictions()
        let resigned = super.resignFirstResponder()
        if resigned {
            releaseEditorInputRestrictions()
        } else if isCurrentlyFocusedInWindow {
            applyAsciiInputRestrictions()
        }
        AsciiInputSourceGuard.shared.leaveAsciiField()
        return resigned
    }

    override func textDidEndEditing(_ notification: Notification) {
        // Release Roman-only restriction on shared window field editor before handing it off to non-ASCII TextFields.
        releaseEditorInputRestrictions()
        super.textDidEndEditing(notification)
        AsciiInputSourceGuard.shared.leaveAsciiField()
    }

    override func viewWillMove(toWindow newWindow: NSWindow?) {
        if newWindow == nil {
            releaseEditorInputRestrictions()
        }
        super.viewWillMove(toWindow: newWindow)
    }

    override func viewDidMoveToWindow() {
        if window == nil {
            releaseEditorInputRestrictions()
        }
        super.viewDidMoveToWindow()
        if window != nil {
            AsciiInputSourceGuard.shared.registerField(self)
        } else {
            releaseEditorInputRestrictions()
            AsciiInputSourceGuard.shared.leaveAsciiField()
        }
    }

    private func releaseEditorInputRestrictions() {
        if let editor = currentEditor() as? NSTextView {
            editor.allowedInputSourceLocales = nil
            editor.inputContext?.allowedInputSourceLocales = nil
        }
        inputContext?.allowedInputSourceLocales = nil
    }

    func applyAsciiInputRestrictions() {
        let roman = [NSAllRomanInputSourcesLocaleIdentifier]
        (cell as? NSTextFieldCell)?.allowedInputSourceLocales = roman
        inputContext?.allowedInputSourceLocales = roman

        if let editor = window?.fieldEditor(true, for: self) as? NSTextView {
            Self.configureFieldEditor(editor, textColor: textColor)
        }
        if let activeEditor = currentEditor() as? NSTextView {
            Self.configureFieldEditor(activeEditor, textColor: textColor)
        }
    }

    fileprivate static func configureFieldEditor(_ editor: NSTextView, textColor: NSColor?) {
        let roman = [NSAllRomanInputSourcesLocaleIdentifier]
        if editor.allowedInputSourceLocales != roman {
            editor.allowedInputSourceLocales = roman
        }
        editor.inputContext?.allowedInputSourceLocales = roman
        editor.isAutomaticQuoteSubstitutionEnabled = false
        editor.isAutomaticDashSubstitutionEnabled = false
        editor.isAutomaticTextReplacementEnabled = false
        editor.isAutomaticSpellingCorrectionEnabled = false
        editor.isAutomaticTextCompletionEnabled = false
        editor.isContinuousSpellCheckingEnabled = false
        editor.allowsUndo = true
        if let textColor {
            editor.insertionPointColor = textColor
        }
    }
}

@MainActor
final class RomanSecureTextField: NSSecureTextField, AsciiCapableTextField {
    override func becomeFirstResponder() -> Bool {
        AsciiInputSourceGuard.shared.registerField(self)
        AsciiInputSourceGuard.shared.enterAsciiField()
        let accepted = super.becomeFirstResponder()
        if accepted {
            applyAsciiInputRestrictions()
            AsciiInputSourceGuard.shared.enterAsciiField()
        } else {
            AsciiInputSourceGuard.shared.leaveAsciiField()
        }
        return accepted
    }

    override func mouseDown(with event: NSEvent) {
        AsciiInputSourceGuard.shared.registerField(self)
        AsciiInputSourceGuard.shared.enterAsciiField()
        applyAsciiInputRestrictions()
        super.mouseDown(with: event)
        applyAsciiInputRestrictions()
        if isCurrentlyFocusedInWindow {
            AsciiInputSourceGuard.shared.enterAsciiField()
        } else {
            AsciiInputSourceGuard.shared.leaveAsciiField()
        }
    }

    override func textDidBeginEditing(_ notification: Notification) {
        super.textDidBeginEditing(notification)
        applyAsciiInputRestrictions()
        AsciiInputSourceGuard.shared.enterAsciiField()
    }

    override func resignFirstResponder() -> Bool {
        releaseEditorInputRestrictions()
        let resigned = super.resignFirstResponder()
        if resigned {
            releaseEditorInputRestrictions()
        } else if isCurrentlyFocusedInWindow {
            applyAsciiInputRestrictions()
        }
        AsciiInputSourceGuard.shared.leaveAsciiField()
        return resigned
    }

    override func textDidEndEditing(_ notification: Notification) {
        releaseEditorInputRestrictions()
        super.textDidEndEditing(notification)
        AsciiInputSourceGuard.shared.leaveAsciiField()
    }

    override func viewWillMove(toWindow newWindow: NSWindow?) {
        if newWindow == nil {
            releaseEditorInputRestrictions()
        }
        super.viewWillMove(toWindow: newWindow)
    }

    override func viewDidMoveToWindow() {
        if window == nil {
            releaseEditorInputRestrictions()
        }
        super.viewDidMoveToWindow()
        if window != nil {
            AsciiInputSourceGuard.shared.registerField(self)
        } else {
            releaseEditorInputRestrictions()
            AsciiInputSourceGuard.shared.leaveAsciiField()
        }
    }

    private func releaseEditorInputRestrictions() {
        if let editor = currentEditor() as? NSTextView {
            editor.allowedInputSourceLocales = nil
            editor.inputContext?.allowedInputSourceLocales = nil
        }
        inputContext?.allowedInputSourceLocales = nil
    }

    func applyAsciiInputRestrictions() {
        let roman = [NSAllRomanInputSourcesLocaleIdentifier]
        (cell as? NSTextFieldCell)?.allowedInputSourceLocales = roman
        inputContext?.allowedInputSourceLocales = roman

        if let editor = window?.fieldEditor(true, for: self) as? NSTextView {
            RomanTextField.configureFieldEditor(editor, textColor: textColor)
        }
        if let activeEditor = currentEditor() as? NSTextView {
            RomanTextField.configureFieldEditor(activeEditor, textColor: textColor)
        }
    }
}

@MainActor
final class AsciiFieldContainerView: NSView {
    private(set) var textField: NSTextField
    private(set) var currentIsSecure: Bool
    var onFocusChange: ((Bool) -> Void)?
    private var responderObservation: NSKeyValueObservation?
    private var keyWindowObservers: [NSObjectProtocol] = []
    private var lastReportedFocused: Bool = false
    var contentInsets = NSEdgeInsets(top: 0, left: 0, bottom: 0, right: 0) {
        didSet {
            if contentInsets.top != oldValue.top
                || contentInsets.left != oldValue.left
                || contentInsets.bottom != oldValue.bottom
                || contentInsets.right != oldValue.right {
                invalidateIntrinsicContentSize()
                needsLayout = true
            }
        }
    }
    var lastAppliedPlaceholder: String?
    var lastAppliedIsMonospaced: Bool?
    var lastAppliedIsDark: Bool?

    init(field: NSTextField, isSecure: Bool) {
        self.textField = field
        self.currentIsSecure = isSecure
        super.init(frame: .zero)
        setContentHuggingPriority(.defaultLow, for: .horizontal)
        setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        setContentHuggingPriority(.required, for: .vertical)
        setContentCompressionResistancePriority(.required, for: .vertical)
        installField(field)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override var intrinsicContentSize: NSSize {
        let fieldHeight = max(15, ceil(textField.cell?.cellSize.height ?? 16))
        return NSSize(
            width: NSView.noIntrinsicMetric,
            height: fieldHeight + contentInsets.top + contentInsets.bottom
        )
    }

    override func layout() {
        super.layout()
        let fieldHeight = max(15, ceil(textField.cell?.cellSize.height ?? 16))
        let availableWidth = max(0, bounds.width - contentInsets.left - contentInsets.right)
        let originY = round((bounds.height - fieldHeight) * 0.5)
        let targetFrame = NSRect(
            x: contentInsets.left,
            y: originY,
            width: availableWidth,
            height: fieldHeight
        )
        if textField.frame != targetFrame {
            textField.frame = targetFrame
        }
    }

    override func resetCursorRects() {
        super.resetCursorRects()
        addCursorRect(bounds, cursor: .iBeam)
    }

    override func mouseDown(with event: NSEvent) {
        guard let win = window, textField.isEnabled, textField.isEditable else {
            super.mouseDown(with: event)
            return
        }
        AsciiInputSourceGuard.shared.registerField(textField)
        AsciiInputSourceGuard.shared.enterAsciiField()
        let locInField = textField.convert(event.locationInWindow, from: nil)
        let wasFocused = (textField as? AsciiCapableTextField)?.isCurrentlyFocusedInWindow ?? false
        if !wasFocused {
            _ = win.makeFirstResponder(textField)
        }
        (textField as? AsciiCapableTextField)?.applyAsciiInputRestrictions()
        if let editor = textField.currentEditor() {
            let utf16Len = (textField.stringValue as NSString).length
            let caretPos = locInField.x <= 0 ? 0 : utf16Len
            editor.selectedRange = NSRange(location: caretPos, length: 0)
        }
    }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        tearDownFocusObservers()
        if let win = window {
            responderObservation = win.observe(\.firstResponder, options: [.initial, .new]) { [weak self] _, _ in
                DispatchQueue.main.async { [weak self] in
                    self?.refreshFocusState()
                }
            }
            let nc = NotificationCenter.default
            keyWindowObservers.append(
                nc.addObserver(forName: NSWindow.didBecomeKeyNotification, object: win, queue: .main) { [weak self] _ in
                    MainActor.assumeIsolated { self?.refreshFocusState() }
                }
            )
            keyWindowObservers.append(
                nc.addObserver(forName: NSWindow.didResignKeyNotification, object: win, queue: .main) { [weak self] _ in
                    MainActor.assumeIsolated { self?.refreshFocusState() }
                }
            )
            refreshFocusState()
        } else if lastReportedFocused {
            lastReportedFocused = false
            onFocusChange?(false)
        }
    }

    private func tearDownFocusObservers() {
        responderObservation?.invalidate()
        responderObservation = nil
        let nc = NotificationCenter.default
        for obs in keyWindowObservers {
            nc.removeObserver(obs)
        }
        keyWindowObservers.removeAll()
    }

    deinit {
        responderObservation?.invalidate()
        let nc = NotificationCenter.default
        for obs in keyWindowObservers {
            nc.removeObserver(obs)
        }
    }

    func refreshFocusState() {
        let nowFocused = (window?.isKeyWindow ?? false)
            && ((textField as? AsciiCapableTextField)?.isCurrentlyFocusedInWindow ?? false)
        if nowFocused != lastReportedFocused {
            lastReportedFocused = nowFocused
            onFocusChange?(nowFocused)
        }
    }

    func replaceField(with newField: NSTextField, isSecure: Bool) {
        let oldField = textField
        oldField.removeFromSuperview()
        textField = newField
        currentIsSecure = isSecure
        lastAppliedPlaceholder = nil
        lastAppliedIsMonospaced = nil
        lastAppliedIsDark = nil
        installField(newField)
        invalidateIntrinsicContentSize()
        needsLayout = true
        layoutSubtreeIfNeeded()
    }

    private func installField(_ field: NSTextField) {
        field.autoresizingMask = []
        field.setContentHuggingPriority(.defaultLow, for: .horizontal)
        field.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        addSubview(field)
        needsLayout = true
    }
}

enum AsciiInputFilter: Equatable {
    case none
    case integer
    case decimal

    func sanitize(_ raw: String, caretUTF16: Int) -> (value: String, caretUTF16: Int, changed: Bool) {
        guard self != .none else { return (raw, caretUTF16, false) }
        var cleanedUnits: [UInt16] = []
        cleanedUnits.reserveCapacity(raw.utf16.count)
        var seenDot = false
        var utf16Offset = 0
        var keptBeforeCaret = 0
        let clampedCaret = max(0, caretUTF16)

        for unit in raw.utf16 {
            let keep: Bool
            switch self {
            case .none:
                keep = true
            case .integer:
                keep = (unit >= 0x30 && unit <= 0x39)
            case .decimal:
                if unit >= 0x30 && unit <= 0x39 {
                    keep = true
                } else if unit == 0x2E && !seenDot {
                    seenDot = true
                    keep = true
                } else {
                    keep = false
                }
            }
            if keep {
                cleanedUnits.append(unit)
                if utf16Offset < clampedCaret {
                    keptBeforeCaret += 1
                }
            }
            utf16Offset += 1
        }
        let cleaned = String(utf16CodeUnits: cleanedUnits, count: cleanedUnits.count)
        return (cleaned, keptBeforeCaret, cleaned != raw)
    }
}

/// Single-line ASCII/Roman-only input field backed by `RomanTextField` / `RomanSecureTextField`.
/// Enforces ASCII input source on focus-in (preventing Chinese Pinyin `。` / `，` punctuation in
/// passwords, gateway IP, hex color, quota, and phone number fields), with optional numeric filtering.
struct AsciiInputField: NSViewRepresentable {
    @Binding var text: String
    var placeholder: String
    var isSecure: Bool = false
    var isMonospaced: Bool = false
    var filter: AsciiInputFilter = .none
    var horizontalInset: CGFloat = 0
    var leadingInset: CGFloat? = nil
    var trailingInset: CGFloat? = nil
    var verticalInset: CGFloat = 0
    var onSubmit: (() -> Void)? = nil

    private var resolvedInsets: NSEdgeInsets {
        NSEdgeInsets(
            top: verticalInset,
            left: leadingInset ?? horizontalInset,
            bottom: verticalInset,
            right: trailingInset ?? horizontalInset
        )
    }

    func makeCoordinator() -> Coordinator {
        Coordinator(self)
    }

    func makeNSView(context: Context) -> AsciiFieldContainerView {
        let theme = context.environment.magpieTheme
        let field = Self.createInnerField(isSecure: isSecure, coordinator: context.coordinator)
        let container = AsciiFieldContainerView(field: field, isSecure: isSecure)
        container.onFocusChange = context.environment.onMagpieInputFocusChange
        container.contentInsets = resolvedInsets
        container.appearance = NSAppearance(named: theme.isDark ? .darkAqua : .aqua)
        applyVisualStyle(to: field, in: container, theme: theme)
        field.stringValue = text
        return container
    }

    func updateNSView(_ container: AsciiFieldContainerView, context: Context) {
        context.coordinator.parent = self
        container.onFocusChange = context.environment.onMagpieInputFocusChange
        container.contentInsets = resolvedInsets
        let theme = context.environment.magpieTheme
        let desiredAppearance = NSAppearance(named: theme.isDark ? .darkAqua : .aqua)
        if container.appearance?.name != desiredAppearance?.name {
            container.appearance = desiredAppearance
        }

        if container.currentIsSecure != isSecure {
            let oldField = container.textField
            let hadFocus = (oldField as? AsciiCapableTextField)?.isCurrentlyFocusedInWindow ?? false
            let savedRange = oldField.currentEditor()?.selectedRange

            context.coordinator.isUpdatingFromSwiftUI = true
            oldField.delegate = nil

            let newField = Self.createInnerField(isSecure: isSecure, coordinator: context.coordinator)
            newField.stringValue = text
            container.replaceField(with: newField, isSecure: isSecure)
            applyVisualStyle(to: newField, in: container, theme: theme)

            if hadFocus, let win = container.window {
                AsciiInputSourceGuard.shared.enterAsciiField()
                _ = win.makeFirstResponder(newField)
                (newField as? AsciiCapableTextField)?.applyAsciiInputRestrictions()
                if let editor = newField.currentEditor() {
                    let utf16Len = (newField.stringValue as NSString).length
                    if let savedRange {
                        let loc = min(savedRange.location, utf16Len)
                        let len = min(savedRange.length, utf16Len - loc)
                        editor.selectedRange = NSRange(location: loc, length: len)
                    } else {
                        editor.selectedRange = NSRange(location: utf16Len, length: 0)
                    }
                }
            }
            context.coordinator.isUpdatingFromSwiftUI = false
            return
        }

        let field = container.textField
        applyVisualStyle(to: field, in: container, theme: theme)

        let hasMarked = (field.currentEditor() as? NSTextView)?.hasMarkedText() ?? false
        if !hasMarked, field.stringValue != text {
            context.coordinator.isUpdatingFromSwiftUI = true
            field.stringValue = text
            if let editor = field.currentEditor(), editor.string != text {
                editor.string = text
            }
            context.coordinator.isUpdatingFromSwiftUI = false
        }
    }

    @MainActor
    private static func createInnerField(isSecure: Bool, coordinator: Coordinator) -> NSTextField {
        let field: NSTextField = isSecure ? RomanSecureTextField() : RomanTextField()
        field.delegate = coordinator
        field.isBordered = false
        field.isBezeled = false
        field.drawsBackground = false
        field.focusRingType = .none
        field.isEditable = true
        field.isSelectable = true
        field.allowsEditingTextAttributes = false
        field.usesSingleLineMode = true

        if let cell = field.cell as? NSTextFieldCell {
            cell.wraps = false
            cell.isScrollable = true
            cell.usesSingleLineMode = true
            cell.allowedInputSourceLocales = [NSAllRomanInputSourcesLocaleIdentifier]
        }
        return field
    }

    @MainActor
    private func applyVisualStyle(
        to field: NSTextField,
        in container: AsciiFieldContainerView,
        theme: MagpieTheme
    ) {
        let styleChanged = container.lastAppliedPlaceholder != placeholder
            || container.lastAppliedIsMonospaced != isMonospaced
            || container.lastAppliedIsDark != theme.isDark

        guard styleChanged else { return }

        let targetFont: NSFont = isMonospaced
            ? NSFont.monospacedSystemFont(ofSize: 12, weight: .regular)
            : NSFont.systemFont(ofSize: 12)
        let resolvedTextColor = NSColor(theme.text)
        let resolvedPlaceholderColor = NSColor(theme.subtle)

        field.font = targetFont
        field.textColor = resolvedTextColor
        (field.cell as? NSTextFieldCell)?.allowedInputSourceLocales = [NSAllRomanInputSourcesLocaleIdentifier]
        field.placeholderAttributedString = NSAttributedString(
            string: placeholder,
            attributes: [
                .foregroundColor: resolvedPlaceholderColor,
                .font: targetFont,
            ]
        )

        if let editor = field.currentEditor() as? NSTextView {
            editor.font = targetFont
            editor.textColor = resolvedTextColor
            editor.insertionPointColor = resolvedTextColor
            RomanTextField.configureFieldEditor(editor, textColor: resolvedTextColor)
        }

        container.lastAppliedPlaceholder = placeholder
        container.lastAppliedIsMonospaced = isMonospaced
        container.lastAppliedIsDark = theme.isDark
        container.invalidateIntrinsicContentSize()
    }

    final class Coordinator: NSObject, NSTextFieldDelegate {
        var parent: AsciiInputField
        var isUpdatingFromSwiftUI = false

        init(_ parent: AsciiInputField) {
            self.parent = parent
        }

        func controlTextDidChange(_ obj: Notification) {
            guard !isUpdatingFromSwiftUI,
                  let field = obj.object as? NSTextField else {
                return
            }
            let editor = field.currentEditor()
            if (editor as? NSTextView)?.hasMarkedText() == true {
                return
            }
            let raw = field.stringValue
            let caretLoc = editor?.selectedRange.location ?? raw.utf16.count
            let filtered = parent.filter.sanitize(raw, caretUTF16: caretLoc)
            if filtered.changed {
                isUpdatingFromSwiftUI = true
                field.stringValue = filtered.value
                if let activeEditor = field.currentEditor(), activeEditor.string != filtered.value {
                    activeEditor.string = filtered.value
                }
                field.currentEditor()?.selectedRange = NSRange(location: filtered.caretUTF16, length: 0)
                isUpdatingFromSwiftUI = false
            }
            if parent.text != filtered.value {
                parent.text = filtered.value
            }
        }

        func control(
            _ control: NSControl,
            textView: NSTextView,
            doCommandBy commandSelector: Selector
        ) -> Bool {
            if commandSelector == #selector(NSResponder.insertNewline(_:))
                || commandSelector == #selector(NSResponder.insertNewlineIgnoringFieldEditor(_:)) {
                if textView.hasMarkedText() {
                    return false
                }
                // Single-line ASCII inputs never insert literal newline characters.
                if !isUpdatingFromSwiftUI,
                   let field = control as? NSTextField {
                    let raw = field.stringValue
                    let filtered = parent.filter.sanitize(raw, caretUTF16: textView.selectedRange.location)
                    if filtered.changed {
                        isUpdatingFromSwiftUI = true
                        field.stringValue = filtered.value
                        if textView.string != filtered.value {
                            textView.string = filtered.value
                        }
                        textView.selectedRange = NSRange(location: filtered.caretUTF16, length: 0)
                        isUpdatingFromSwiftUI = false
                    }
                    if parent.text != filtered.value {
                        parent.text = filtered.value
                    }
                }
                if commandSelector == #selector(NSResponder.insertNewline(_:)) {
                    parent.onSubmit?()
                }
                return true
            }
            if commandSelector == #selector(NSTextView.complete(_:)) {
                return true
            }
            if commandSelector == #selector(NSResponder.cancelOperation(_:)),
               !textView.hasMarkedText() {
                control.window?.cancelOperation(nil)
                return true
            }
            return false
        }
    }
}

/// Multiline SMS body editor backed by NSTextView:
/// - Return/Enter ALWAYS inserts a newline (never auto-submits SMS)
/// - Respects Pinyin IME `hasMarkedText()` composition without interference
/// - Supports standard ⌘C/⌘V/⌘X/⌘A/⌘Z via MainMenu
struct PinyinSafeSmsEditor: NSViewRepresentable {
    @Binding var text: String
    var placeholder: String
    var isDark: Bool
    var textColor: NSColor
    var placeholderColor: NSColor

    func makeCoordinator() -> Coordinator {
        Coordinator(self)
    }

    func makeNSView(context: Context) -> NSScrollView {
        let scrollView = NSScrollView()
        scrollView.drawsBackground = false
        scrollView.hasVerticalScroller = true
        scrollView.hasHorizontalScroller = false
        scrollView.autohidesScrollers = true
        scrollView.borderType = .noBorder
        let thinScroller = MagpieThinOverlayScroller()
        thinScroller.isDark = isDark
        scrollView.verticalScroller = thinScroller
        scrollView.scrollerStyle = .overlay

        let textView = PlaceholderTextView()
        textView.delegate = context.coordinator
        textView.onFocusChange = context.environment.onMagpieInputFocusChange
        textView.drawsBackground = false
        textView.isRichText = false
        textView.importsGraphics = false
        textView.allowsUndo = true
        textView.isAutomaticQuoteSubstitutionEnabled = false
        textView.isAutomaticDashSubstitutionEnabled = false
        textView.isAutomaticTextReplacementEnabled = false
        textView.isAutomaticTextCompletionEnabled = false
        textView.isContinuousSpellCheckingEnabled = false
        textView.font = NSFont.systemFont(ofSize: 12)
        textView.textContainerInset = NSSize(width: 4, height: 6)
        textView.textContainer?.lineFragmentPadding = 4
        textView.textContainer?.widthTracksTextView = true
        textView.minSize = NSSize(width: 0, height: 52)
        textView.maxSize = NSSize(width: CGFloat.greatestFiniteMagnitude, height: CGFloat.greatestFiniteMagnitude)
        textView.isVerticallyResizable = true
        textView.isHorizontallyResizable = false
        textView.autoresizingMask = [.width, .height]
        textView.string = text
        textView.placeholderString = placeholder
        textView.placeholderColor = placeholderColor
        textView.textColor = textColor
        textView.insertionPointColor = textColor

        scrollView.documentView = textView
        context.coordinator.textView = textView
        return scrollView
    }

    func updateNSView(_ scrollView: NSScrollView, context: Context) {
        context.coordinator.parent = self
        let desiredAppearance = NSAppearance(named: isDark ? .darkAqua : .aqua)
        if scrollView.appearance?.name != desiredAppearance?.name {
            scrollView.appearance = desiredAppearance
        }
        if let thin = scrollView.verticalScroller as? MagpieThinOverlayScroller, thin.isDark != isDark {
            thin.isDark = isDark
            thin.needsDisplay = true
        }
        if scrollView.scrollerStyle != .overlay {
            scrollView.scrollerStyle = .overlay
        }
        guard let textView = context.coordinator.textView else { return }
        textView.onFocusChange = context.environment.onMagpieInputFocusChange
        textView.placeholderString = placeholder
        textView.placeholderColor = placeholderColor
        if textView.textColor != textColor {
            textView.textColor = textColor
        }
        if textView.insertionPointColor != textColor {
            textView.insertionPointColor = textColor
        }

        // Never overwrite NSTextView contents mid-Pinyin composition (`hasMarkedText()`).
        if !textView.hasMarkedText(), textView.string != text {
            textView.string = text
            textView.needsDisplay = true
        }
    }

    final class Coordinator: NSObject, NSTextViewDelegate {
        var parent: PinyinSafeSmsEditor
        weak var textView: PlaceholderTextView?

        init(_ parent: PinyinSafeSmsEditor) {
            self.parent = parent
        }

        func textDidChange(_ notification: Notification) {
            guard let tv = notification.object as? PlaceholderTextView else { return }
            tv.needsDisplay = true
            // Even during composition, keep SwiftUI counter updated without mutating NSTextView.string back.
            if parent.text != tv.string {
                parent.text = tv.string
            }
        }
    }
}

final class PlaceholderTextView: NSTextView {
    var onFocusChange: ((Bool) -> Void)?
    private var responderObservation: NSKeyValueObservation?
    private var keyWindowObservers: [NSObjectProtocol] = []
    private var lastReportedFocused: Bool = false

    var placeholderString: String = "" {
        didSet {
            if placeholderString != oldValue {
                needsDisplay = true
            }
        }
    }
    var placeholderColor: NSColor = .placeholderTextColor {
        didSet {
            if placeholderColor != oldValue {
                needsDisplay = true
            }
        }
    }

    override func viewWillMove(toWindow newWindow: NSWindow?) {
        if newWindow == nil {
            if hasMarkedText() {
                inputContext?.discardMarkedText()
                unmarkText()
            }
            if window?.firstResponder === self {
                _ = window?.makeFirstResponder(nil)
            }
        }
        super.viewWillMove(toWindow: newWindow)
    }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        responderObservation?.invalidate()
        responderObservation = nil
        let nc = NotificationCenter.default
        for obs in keyWindowObservers {
            nc.removeObserver(obs)
        }
        keyWindowObservers.removeAll()

        if let win = window {
            responderObservation = win.observe(\.firstResponder, options: [.initial, .new]) { [weak self] _, _ in
                DispatchQueue.main.async { [weak self] in
                    self?.refreshFocusState()
                }
            }
            keyWindowObservers.append(
                nc.addObserver(forName: NSWindow.didBecomeKeyNotification, object: win, queue: .main) { [weak self] _ in
                    MainActor.assumeIsolated { self?.refreshFocusState() }
                }
            )
            keyWindowObservers.append(
                nc.addObserver(forName: NSWindow.didResignKeyNotification, object: win, queue: .main) { [weak self] _ in
                    MainActor.assumeIsolated { self?.refreshFocusState() }
                }
            )
            refreshFocusState()
        } else if lastReportedFocused {
            lastReportedFocused = false
            onFocusChange?(false)
        }
    }

    private func refreshFocusState() {
        let nowFocused = (window?.isKeyWindow ?? false) && (window?.firstResponder === self)
        if nowFocused != lastReportedFocused {
            lastReportedFocused = nowFocused
            onFocusChange?(nowFocused)
        }
    }

    deinit {
        responderObservation?.invalidate()
        let nc = NotificationCenter.default
        for obs in keyWindowObservers {
            nc.removeObserver(obs)
        }
    }

    override func didChangeText() {
        super.didChangeText()
        needsDisplay = true
    }

    override func setMarkedText(_ string: Any, selectedRange: NSRange, replacementRange: NSRange) {
        super.setMarkedText(string, selectedRange: selectedRange, replacementRange: replacementRange)
        needsDisplay = true
    }

    override func unmarkText() {
        super.unmarkText()
        needsDisplay = true
    }

    override func complete(_ sender: Any?) {
        // Suppress AppKit word-completion dictionary popup inside the menu-bar panel.
    }

    override func doCommand(by selector: Selector) {
        if selector == #selector(NSTextView.complete(_:)) {
            return
        }
        if selector == #selector(NSResponder.cancelOperation(_:)), !hasMarkedText() {
            window?.cancelOperation(nil)
            return
        }
        super.doCommand(by: selector)
    }

    override func draw(_ dirtyRect: NSRect) {
        super.draw(dirtyRect)
        if string.isEmpty && !hasMarkedText() && !placeholderString.isEmpty {
            let attrs: [NSAttributedString.Key: Any] = [
                .font: font ?? NSFont.systemFont(ofSize: 12),
                .foregroundColor: placeholderColor,
            ]
            let inset = textContainerInset
            let padding = textContainer?.lineFragmentPadding ?? 4
            let rect = NSRect(
                x: inset.width + padding,
                y: inset.height,
                width: max(0, bounds.width - (inset.width + padding) * 2),
                height: max(0, bounds.height - inset.height * 2)
            )
            (placeholderString as NSString).draw(in: rect, withAttributes: attrs)
        }
    }
}

private struct MagpieInputFocusCallbackKey: EnvironmentKey {
    static let defaultValue: ((Bool) -> Void)? = nil
}

extension EnvironmentValues {
    var onMagpieInputFocusChange: ((Bool) -> Void)? {
        get { self[MagpieInputFocusCallbackKey.self] }
        set { self[MagpieInputFocusCallbackKey.self] = newValue }
    }
}

/// Styled Magpie input container with active focus ring.
struct MagpieInputBox<Content: View>: View {
    @Environment(\.magpieTheme) private var theme
    var cornerRadius: CGFloat = 8
    var isFocused: Bool? = nil
    @ViewBuilder let content: () -> Content

    @State private var isChildFocused: Bool = false

    private var resolvedFocused: Bool {
        isFocused ?? isChildFocused
    }

    var body: some View {
        let active = resolvedFocused
        content()
            .environment(\.onMagpieInputFocusChange) { focused in
                if isChildFocused != focused {
                    isChildFocused = focused
                }
            }
            .background(
                RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                    .fill(active ? theme.card : theme.canvas)
            )
            .overlay(
                RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                    .strokeBorder(active ? theme.accent : theme.border, lineWidth: 1)
            )
            .overlay(
                RoundedRectangle(cornerRadius: cornerRadius + 2, style: .continuous)
                    .strokeBorder(
                        active ? theme.accent.opacity(theme.isDark ? 0.28 : 0.18) : Color.clear,
                        lineWidth: 2.5
                    )
                    .padding(-2)
                    .allowsHitTesting(false)
            )
            .animation(.easeOut(duration: 0.14), value: active)
    }
}
