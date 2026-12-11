import Foundation

public enum ConversionKeyLabel: String, Sendable {
    case normal = "変換"
    case convertSelection = "範囲を変換"
    case correctSelection = "範囲を直す"

    public init(selection: String) {
        guard !selection.isEmpty else {
            self = .normal
            return
        }
        let japanese = selection.range(
            of: #"[\p{Hiragana}\p{Katakana}\p{Han}ーｰ]"#, options: .regularExpression
        )
        self = japanese == nil ? .convertSelection : .correctSelection
    }
}

public struct ConversionSnapshot: Equatable, Sendable {
    public let source: String
    public let textToReplace: String
    public let revision: UInt64
    public let expectedSuffix: String

    public init(
        source: String,
        textToReplace: String? = nil,
        revision: UInt64,
        expectedSuffix: String
    ) {
        self.source = source
        self.textToReplace = textToReplace ?? source
        self.revision = revision
        self.expectedSuffix = expectedSuffix
    }
}

public struct CompositionTracker: Equatable, Sendable {
    public private(set) var source = ""
    public private(set) var revision: UInt64 = 0
    public private(set) var isReplaceable = true

    public var expectedSuffix: String {
        String(source.suffix(maximumSuffixLength))
    }

    public var hasComposition: Bool {
        !source.isEmpty
    }

    private let maximumSourceLength: Int
    private let maximumSuffixLength: Int

    public init(maximumSourceLength: Int = 512, maximumSuffixLength: Int = 32) {
        precondition(maximumSourceLength > 0)
        precondition(maximumSuffixLength > 0)
        self.maximumSourceLength = maximumSourceLength
        self.maximumSuffixLength = maximumSuffixLength
    }

    public mutating func append(_ text: String) {
        guard !text.isEmpty else {
            return
        }

        if !isReplaceable {
            reset()
        }

        source.append(text)
        let overflow = source.count - maximumSourceLength
        if overflow > 0 {
            source.removeFirst(overflow)
        }
        revision &+= 1
    }

    @discardableResult
    public mutating func startComposition(with text: String) -> Bool {
        guard !text.isEmpty, text.count <= maximumSourceLength else {
            return false
        }
        source = text
        isReplaceable = true
        revision &+= 1
        return true
    }

    @discardableResult
    public mutating func deleteLast() -> Bool {
        guard isReplaceable, !source.isEmpty else {
            return false
        }
        source.removeLast()
        revision &+= 1
        return true
    }

    public mutating func invalidate() {
        isReplaceable = false
        revision &+= 1
    }

    public mutating func reset() {
        source.removeAll(keepingCapacity: true)
        isReplaceable = true
        revision &+= 1
    }

    public func matches(documentContextBeforeInput context: String?) -> Bool {
        guard
            isReplaceable,
            !expectedSuffix.isEmpty,
            let context
        else {
            return false
        }
        return context.hasSuffix(expectedSuffix)
    }

    public func snapshot() -> ConversionSnapshot? {
        guard isReplaceable, !source.isEmpty else {
            return nil
        }

        return ConversionSnapshot(
            source: source,
            textToReplace: source,
            revision: revision,
            expectedSuffix: expectedSuffix
        )
    }
}
