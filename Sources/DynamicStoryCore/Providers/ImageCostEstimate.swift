import Foundation

/// A local estimate based on an entered rate and the number of images in this request.
public struct ImageCostEstimate: Sendable, Equatable {
    public let frameCount: Int
    public let pricePerImage: Decimal?
    public let currencyCode: String?

    public init(frameCount: Int, enteredPrice: String, currencyCode: String, locale: Locale = .current) {
        self.frameCount = frameCount
        self.pricePerImage = Self.parsePrice(enteredPrice, locale: locale)

        let normalizedCode = currencyCode.trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
        self.currencyCode = Locale.Currency.isoCurrencies.contains(.init(normalizedCode)) ? normalizedCode : nil
    }

    public var estimatedTotal: Decimal? {
        guard frameCount >= 0, currencyCode != nil, var pricePerImage else { return nil }
        var count = Decimal(frameCount)
        var total: Decimal = 0
        guard NSDecimalMultiply(&total, &pricePerImage, &count, .plain) == .noError else { return nil }
        return total
    }

    private static func parsePrice(_ text: String, locale: Locale) -> Decimal? {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        let canonical = trimmed.replacingOccurrences(of: locale.decimalSeparator ?? ".", with: ".")
        let parts = canonical.split(separator: ".", omittingEmptySubsequences: false)
        let digitCount = parts.reduce(0) { $0 + $1.utf8.count }
        guard parts.count <= 2, (1...38).contains(digitCount),
              parts.allSatisfy({ $0.utf8.allSatisfy { (48...57).contains($0) } }) else { return nil }
        // Foundation's Decimal parser also accepts partial numbers. Check the whole input first.
        return Decimal(string: canonical, locale: Locale(identifier: "en_US_POSIX"))
    }
}
