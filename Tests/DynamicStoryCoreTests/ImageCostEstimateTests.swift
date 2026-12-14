import Foundation
import Testing
import DynamicStoryCore

@Suite("Local image cost estimates")
struct ImageCostEstimateTests {
    private let english = Locale(identifier: "en_US_POSIX")

    @Test("The same rate covers one trial or only the images in a batch")
    func costsUseRequestedImageCount() {
        let trial = ImageCostEstimate(frameCount: 1, enteredPrice: "0.0435", currencyCode: " usd ", locale: english)
        let remaining = ImageCostEstimate(frameCount: 7, enteredPrice: "0.0435", currencyCode: "USD", locale: english)

        #expect(trial.currencyCode == "USD")
        #expect(trial.estimatedTotal == Decimal(string: "0.0435", locale: english))
        #expect(remaining.estimatedTotal == Decimal(string: "0.3045", locale: english))
    }

    @Test("Unknown or invalid prices never produce a zero estimate", arguments: [
        "", " ", "free", "0.2 USD", "-1", ".", "1.2.3", "1e-3", "0,05", "1 000",
        "0.000000000000000000000000000000000000000001",
    ])
    func malformedPricesStayUnknown(_ price: String) {
        let estimate = ImageCostEstimate(frameCount: 3, enteredPrice: price, currencyCode: "USD", locale: english)
        #expect(estimate.pricePerImage == nil)
        #expect(estimate.estimatedTotal == nil)
    }

    @Test("An entered zero still needs a known currency")
    func acceptsExplicitZero() {
        let entered = ImageCostEstimate(frameCount: 4, enteredPrice: "0", currencyCode: "CNY", locale: english)
        let missingCurrency = ImageCostEstimate(frameCount: 4, enteredPrice: "0", currencyCode: "", locale: english)
        let invalidCurrency = ImageCostEstimate(frameCount: 4, enteredPrice: "0", currencyCode: "ZZZ", locale: english)

        #expect(entered.estimatedTotal == 0)
        #expect(missingCurrency.estimatedTotal == nil)
        #expect(invalidCurrency.estimatedTotal == nil)
    }

    @Test("A localized decimal separator and a saved decimal value yield the same total")
    func acceptsLocalDecimalSeparator() {
        let french = Locale(identifier: "fr_FR")
        let entered = ImageCostEstimate(frameCount: 3, enteredPrice: "0,025", currencyCode: "EUR", locale: french)
        let saved = ImageCostEstimate(frameCount: 3, enteredPrice: "0.025", currencyCode: "EUR", locale: french)

        #expect(entered == saved)
        #expect(entered.estimatedTotal == Decimal(string: "0.075", locale: english))
    }
}
