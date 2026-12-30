import Foundation
import SSFModels

protocol AddressBookViewModelFactoryProtocol {
    func buildCellViewModels(
        savedContacts: [Contact],
        recentContacts: [ContactType],
        cellsDelegate: ContactTableCellModelDelegate,
        locale: Locale
    ) -> [ContactsTableSectionModel]
}

struct ContactsTableSectionModel {
    let name: String
    let cellViewModels: [ContactTableCellModel]
}

final class AddressBookViewModelFactory: AddressBookViewModelFactoryProtocol {
    func buildCellViewModels(
        savedContacts: [Contact],
        recentContacts: [ContactType],
        cellsDelegate: ContactTableCellModelDelegate,
        locale: Locale
    ) -> [ContactsTableSectionModel] {
        let recentContactsViewModels = recentContacts.map { contactType in
            ContactTableCellModel(contactType: contactType, delegate: cellsDelegate)
        }
        let recentContactsSection = ContactsTableSectionModel(
            name: R.string.localizable.contactsRecent(preferredLanguages: locale.rLanguages),
            cellViewModels: recentContactsViewModels
        )

        let sortedContacts = savedContacts.sorted {
            let lhs = $0.name.trimmingCharacters(in: .whitespacesAndNewlines)
            let rhs = $1.name.trimmingCharacters(in: .whitespacesAndNewlines)
            let order = lhs.compare(rhs, options: .caseInsensitive, locale: locale)
            return order == .orderedSame ? $0.address < $1.address : order == .orderedAscending
        }
        let grouped = Dictionary(grouping: sortedContacts) { contact in
            let name = contact.name.trimmingCharacters(in: .whitespacesAndNewlines)
            return name.first.map { String($0).uppercased(with: locale) } ?? "#"
        }
        let initials = grouped.keys.sorted { $0.compare($1, locale: locale) == .orderedAscending }
        let savedContactsSections = initials.map { initial in
            let contacts = grouped[initial] ?? []
            let cellModels = contacts.map { contact in
                ContactTableCellModel(contactType: .saved(contact), delegate: cellsDelegate)
            }
            return ContactsTableSectionModel(name: initial, cellViewModels: cellModels)
        }
        return recentContacts.isEmpty ? savedContactsSections : [recentContactsSection] + savedContactsSections
    }
}
