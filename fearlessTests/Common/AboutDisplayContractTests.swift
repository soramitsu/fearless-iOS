import XCTest
@testable import fearless

final class AboutDisplayContractTests: XCTestCase {
    func testEveryAboutRowRetainsItsOwnDestinationInDisplayedOrder() throws {
        let (factory, urls) = try fixture()
        let models = factory.createAboutItemViewModels(locale: Locale(identifier: "en"))
        XCTAssertEqual(models.count, 15)
        let expected = Array(urls.prefix(10)) + [urls[0].appendingPathComponent("support", isDirectory: true)] + Array(urls.suffix(2))
        XCTAssertEqual(models.compactMap(destination), expected)
        guard case .fontLicenses = models[14].action else { return XCTFail("Missing font license action") }
        XCTAssertTrue(models.allSatisfy { !$0.title.isEmpty })
    }

    func testWebsiteShowsHostWhileProfileRowsShowHostAndPath() throws {
        let (factory, _) = try fixture()
        let models = factory.createAboutItemViewModels(locale: Locale(identifier: "en"))
        XCTAssertEqual(models[0].subtitle, "destination0.example")
        for index in 2 ... 9 {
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
        XCTAssertNil(models[12].subtitle); XCTAssertNil(models[13].subtitle)
        XCTAssertNotNil(models[12].icon); XCTAssertNotNil(models[13].icon)
    }

    func testLocaleChangePreservesDestinationsAndRebuildsVisibleLabels() throws {
        let (factory, _) = try fixture()
        let english = factory.createAboutItemViewModels(locale: Locale(identifier: "en"))
        let japanese = factory.createAboutItemViewModels(locale: Locale(identifier: "ja"))
        XCTAssertEqual(english.map(destination), japanese.map(destination))
        XCTAssertNotEqual(english[0].title, japanese[0].title)
        XCTAssertTrue(japanese.allSatisfy { !$0.title.isEmpty })
    }

    func testContactEmailRemainsVisibleAlongsideTheSupportWebsite() throws {
        let (factory, _) = try fixture()
        let models = factory.createAboutItemViewModels(locale: Locale(identifier: "en"))
        guard case .email = models[11].action else { return XCTFail("Missing email action") }
        XCTAssertEqual(models[11].subtitle, "support@example.test")
    }

    private func destination(_ model: AboutViewModel) -> URL? {
        guard case let .website(url) = model.action else { return nil }
        return url
    }

    private func fixture() throws -> (AboutViewModelFactory, [URL]) {
        let urls = try (0 ..< 13).map { index in
            try XCTUnwrap(URL(string: "https://destination\(index).example/profile/\(index)?source=about"))
        }
        let about = AboutData(
            websiteUrl: urls[0], opensourceUrl: urls[1], twitter: urls[2], youTube: urls[3],
            instagram: urls[4], medium: urls[5], wiki: urls[6],
            telegram: TelegramData(fearlessWallet: urls[7], fearlessAnnouncements: urls[8], fearlessHappiness: urls[9]),
            writeUs: SupportData(title: "Contact", subject: "", details: "", email: "support@example.test"), version: "9.8.7-beta.6",
            legal: LegalData(termsUrl: urls[11], privacyPolicyUrl: urls[12])
        )
        return (AboutViewModelFactory(about: about), urls)
    }
}
