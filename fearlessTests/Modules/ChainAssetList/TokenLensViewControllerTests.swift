import XCTest
import UIKit
@testable import fearless

final class TokenLensViewControllerTests: XCTestCase {
    @MainActor
    func testGeneratedDesignColorsExistInApplicationBundleForEveryAppearance() throws {
        XCTAssertEqual(FWTokens.sourceSHA256, "18180aa767b87b8ac0bb767622e172328d95145817a1475a840905eec55b4315")
        let bundle = Bundle(for: ChainAssetListViewController.self)
        for style in [UIUserInterfaceStyle.light, .dark] {
            for contrast in [UIAccessibilityContrast.normal, .high] {
                let traits = UITraitCollection(traitsFrom: [
                    UITraitCollection(userInterfaceStyle: style),
                    UITraitCollection(accessibilityContrast: contrast)
                ])
                for name in FWTokens.colorsets {
                    let color = try XCTUnwrap(UIColor(named: name, in: bundle, compatibleWith: traits), name)
                    XCTAssertGreaterThan(color.resolvedColor(with: traits).cgColor.alpha, 0, name)
                }
            }
        }
    }

    @MainActor
    func testIncreasedContrastUsesTheGeneratedAlternateTextColor() throws {
        let color = try XCTUnwrap(UIColor(named: "fwTextSecondary", in: Bundle(for: ChainAssetListViewController.self), compatibleWith: nil))
        let normal = color.resolvedColor(with: UITraitCollection(accessibilityContrast: .normal))
        let high = color.resolvedColor(with: UITraitCollection(accessibilityContrast: .high))
        XCTAssertFalse(normal.isEqual(high))
        XCTAssertTrue(high.isEqual(UIColor(red: 213 / 255.0, green: 218 / 255.0, blue: 234 / 255.0, alpha: 1)))
    }
}
