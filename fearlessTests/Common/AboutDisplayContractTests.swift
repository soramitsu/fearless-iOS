import XCTest
@testable import fearless

final class AboutDisplayContractTests: XCTestCase {
    func testEveryAboutRowRetainsItsOwnDestinationInDisplayedOrder() throws {
        let (factory, urls) = try fixture()
        let models = factory.createAboutItemViewModels(locale: Locale(identifier: "en"))
        XCTAssertEqual(models.count, 13)
        XCTAssertEqual(models.map(\.url), urls.map(Optional.some))
        XCTAssertTrue(models.allSatisfy { !$0.title.isEmpty })
    }

    func testWebsiteShowsHostWhileProfileRowsShowHostAndPath() throws {
        let (factory, _) = try fixture()
        let models = factory.createAboutItemViewModels(locale: Locale(identifier: "en"))
        XCTAssertEqual(models[0].subtitle, "destination0.example")
        for index in 2 ... 10 {
            XCTAssertEqual(models[index].subtitle, "destination\(index).example/profile/\(index)")
        }
    }

    func testVersionRowShowsExactBuildVersion() throws {
        let (factory, _) = try fixture()
        let models = factory.createAboutItemViewModels(locale: Locale(identifier: "en"))
        XCTAssertEqual(models[1].subtitle, "App version 9.8.7-beta.6")
    }

    func testLegalRowsDoNotDisplayMisleadingProfileSubtitles() throws {
        let (factory, _) = try fixture()
        let models = factory.createAboutItemViewModels(locale: Locale(identifier: "en"))
        XCTAssertNil(models[11].subtitle); XCTAssertNil(models[12].subtitle)
        XCTAssertNotNil(models[11].icon); XCTAssertNotNil(models[12].icon)
    }

    func testLocaleChangePreservesDestinationsAndRebuildsVisibleLabels() throws {
        let (factory, _) = try fixture()
        let english = factory.createAboutItemViewModels(locale: Locale(identifier: "en"))
        let japanese = factory.createAboutItemViewModels(locale: Locale(identifier: "ja"))
        XCTAssertEqual(english.map(\.url), japanese.map(\.url))
        XCTAssertNotEqual(english[0].title, japanese[0].title)
        XCTAssertTrue(japanese.allSatisfy { !$0.title.isEmpty })
    }

    func testHostlessSupportDestinationDoesNotInventHostOrLoseTheTarget() throws {
        let support = try XCTUnwrap(URL(string: "mailto:support@example.test"))
        let (factory, _) = try fixture(support: support)
        let models = factory.createAboutItemViewModels(locale: Locale(identifier: "en"))
        XCTAssertNil(models[10].subtitle)
        XCTAssertEqual(models[10].url, support)
    }

    private func fixture(support: URL? = nil) throws -> (AboutViewModelFactory, [URL]) {
        var urls = try (0 ..< 13).map { index in
            try XCTUnwrap(URL(string: "https://destination\(index).example/profile/\(index)?source=about"))
        }
        if let support { urls[10] = support }
        let about = AboutData(
            websiteUrl: urls[0], opensourceUrl: urls[1], twitter: urls[2], youTube: urls[3],
            instagram: urls[4], medium: urls[5], wiki: urls[6],
            telegram: TelegramData(fearlessWallet: urls[7], fearlessAnnouncements: urls[8], fearlessHappiness: urls[9]),
            supportUrl: urls[10], version: "9.8.7-beta.6",
            legal: LegalData(termsUrl: urls[11], privacyPolicyUrl: urls[12])
        )
        return (AboutViewModelFactory(about: about), urls)
    }
}
