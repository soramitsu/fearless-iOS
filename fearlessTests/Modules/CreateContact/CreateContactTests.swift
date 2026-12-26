import SoraFoundation
import SSFModels
import UIKit
import XCTest
@testable import fearless

@MainActor
final class CreateContactTests: XCTestCase {
    private let output = CreatedContacts()
    private let view = ContactForm()
    private let alice = "5GrwvaEF5zXb26Fz9rcQpDWS57CtERHpNehXCPcNoHGKutQY"

    private func makePresenter() -> CreateContactPresenter {
        let presenter = CreateContactPresenter(
            interactor: CreateContactInteractor(),
            router: CreateContactRouter(),
            localizationManager: LocalizationManager.shared,
            viewModelFactory: CreateContactViewModelFactory(),
            moduleOutput: output,
            chain: SelectAssetContractFixture.asset().chain,
            address: alice
        )
        presenter.didLoad(view: view)
        return presenter
    }

    func testWhitespaceOnlyNameIsInvalidAndCannotBeSubmitted() {
        let presenter = makePresenter()
        presenter.nameTextDidChanged(" \t  ")
        XCTAssertFalse(view.valid)
        presenter.didTapCreateButton()
        XCTAssertTrue(output.contacts.isEmpty)
    }

    func testLateSubmitAfterInvalidEditDoesNotSave() {
        let presenter = makePresenter()
        presenter.nameTextDidChanged("Alice")
        XCTAssertTrue(view.valid)
        presenter.addressTextDidChanged("invalid")
        XCTAssertFalse(view.valid)
        presenter.didTapCreateButton()
        XCTAssertTrue(output.contacts.isEmpty)
    }

    func testRepeatedSubmitCreatesOnlyOneTrimmedContact() {
        let presenter = makePresenter()
        presenter.nameTextDidChanged("  Alice B.  ")
        presenter.didTapCreateButton()
        presenter.didTapCreateButton()
        XCTAssertEqual(output.contacts, [Contact(name: "Alice B.", address: alice, chainId: "Alpha")])
    }
}

private final class ContactForm: UIViewController, CreateContactViewInput {
    var valid = false
    func didReceive(locale _: Locale) {}
    func didReceive(viewModel _: CreateContactViewModel) {}
    func updateState(isValid: Bool) {
        valid = isValid
    }
}

private final class CreatedContacts: CreateContactModuleOutput {
    var contacts: [Contact] = []
    func didCreate(contact: Contact) {
        contacts.append(contact)
    }
}
