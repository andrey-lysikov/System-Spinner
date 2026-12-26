//  Copyright © AndreyLysikov
//  SPDX-License-Identifier: Apache-2.0

import Contacts
import Foundation

struct SpotlightContactSnapshot: Sendable {
    let identifier: String
    let givenName: String
    let familyName: String
    let organizationName: String
    let jobTitle: String
    let emails: [String]
    let phones: [String]
    let addresses: [String]

    init(
        identifier: String,
        givenName: String = "",
        familyName: String = "",
        organizationName: String = "",
        jobTitle: String = "",
        emails: [String] = [],
        phones: [String] = [],
        addresses: [String] = []
    ) {
        self.identifier = identifier
        self.givenName = givenName
        self.familyName = familyName
        self.organizationName = organizationName
        self.jobTitle = jobTitle
        self.emails = emails
        self.phones = phones
        self.addresses = addresses
    }

    init(contact: CNContact) {
        identifier = contact.identifier
        givenName = contact.givenName
        familyName = contact.familyName
        organizationName = contact.organizationName
        jobTitle = contact.jobTitle
        emails = contact.emailAddresses.map { String($0.value) }
        phones = contact.phoneNumbers.map { $0.value.stringValue }
        addresses = contact.postalAddresses.map {
            CNPostalAddressFormatter.string(from: $0.value, style: .mailingAddress)
                .replacingOccurrences(of: "\n", with: ", ")
        }
    }

    var fullName: String {
        let name = [givenName, familyName].map { $0.trimmingCharacters(in: .whitespaces) }
            .filter { !$0.isEmpty }.joined(separator: " ")
        if !name.isEmpty { return name }
        if !organizationName.isEmpty { return organizationName }
        return emails.first ?? phones.first ?? localizedString("Unknown contact")
    }
}

@MainActor
final class SpotlightContactsSource: SpotlightSearchSource {
    let source: SpotlightSource = .contacts

    init() {}

    func search(query: String, limit: Int) async throws -> [SpotlightResult] {
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, limit > 0 else { return [] }

        let store = CNContactStore()
        if CNContactStore.authorizationStatus(for: .contacts) != .authorized {
            _ = try? await store.requestAccess(for: .contacts)
        }
        guard CNContactStore.authorizationStatus(for: .contacts) == .authorized else {
            throw SpotlightSearchError.permissionDenied(.contacts)
        }
        try Task.checkCancellation()

        let keys = [
            CNContactIdentifierKey, CNContactGivenNameKey, CNContactFamilyNameKey, CNContactOrganizationNameKey,
            CNContactJobTitleKey, CNContactEmailAddressesKey, CNContactPhoneNumbersKey, CNContactPostalAddressesKey,
        ] as [CNKeyDescriptor]

        let forms = SpotlightLanguageParser.queryForms(trimmed)
        var predicates: [NSPredicate] = forms.flatMap { form in
            [
                CNContact.predicateForContacts(matchingName: form),
                CNContact.predicateForContacts(matchingEmailAddress: form),
            ]
        }
        if predicates.isEmpty {
            predicates = [CNContact.predicateForContacts(matchingName: trimmed)]
        }
        let digits = trimmed.filter(\.isNumber)
        if digits.count >= 3 {
            predicates.append(CNContact.predicateForContacts(matching: CNPhoneNumber(stringValue: trimmed)))
        }

        var byIdentifier: [String: SpotlightContactSnapshot] = [:]
        var firstError: Error?
        for predicate in predicates {
            do {
                for contact in try store.unifiedContacts(matching: predicate, keysToFetch: keys) {
                    byIdentifier[contact.identifier] = SpotlightContactSnapshot(contact: contact)
                }
            } catch {
                if firstError == nil { firstError = error }
            }
        }

        if byIdentifier.isEmpty, let firstError {
            throw SpotlightOperationError(
                message: String(format: localizedString("Contacts search failed: %@"), firstError.localizedDescription)
            )
        }

        let scored: [(snapshot: SpotlightContactSnapshot, score: Int)] = byIdentifier.values.map { snapshot in
            var score = SpotlightRelevance.score(
                title: snapshot.fullName,
                subtitle: ([snapshot.organizationName] + snapshot.emails).filter { !$0.isEmpty }.joined(separator: " "),
                detail: snapshot.phones.joined(separator: " "),
                query: trimmed
            )
            if digits.count >= 3 {
                let phoneDigits = snapshot.phones.map { $0.filter(\.isNumber) }
                if phoneDigits.contains(where: { $0.contains(digits) }) { score += 120 }
            }
            return (snapshot, score)
        }
        let ordered = scored.sorted { lhs, rhs in
            if lhs.score != rhs.score { return lhs.score > rhs.score }
            let order = lhs.snapshot.fullName.localizedStandardCompare(rhs.snapshot.fullName)
            if order != .orderedSame { return order == .orderedAscending }
            return lhs.snapshot.identifier < rhs.snapshot.identifier
        }

        return Array(ordered.prefix(limit).map { Self.makeResult(from: $0.snapshot) })
    }

    static func actionURL(for identifier: String) -> URL? {
        let allowed = CharacterSet.alphanumerics.union(CharacterSet(charactersIn: "-._~:"))
        guard let encoded = identifier.addingPercentEncoding(withAllowedCharacters: allowed) else { return nil }
        return URL(string: "addressbook://\(encoded)")
    }

    static func makeResult(for contact: CNContact) -> SpotlightResult {
        makeResult(from: SpotlightContactSnapshot(contact: contact))
    }

    static func makeResult(from snapshot: SpotlightContactSnapshot) -> SpotlightResult {
        let url = actionURL(for: snapshot.identifier)
        let subtitle = SpotlightFormatting.nonEmpty(snapshot.organizationName) ?? snapshot.emails.first ?? snapshot.phones.first ?? ""
        let contactDetails = [snapshot.phones.first, snapshot.emails.first].compactMap { $0 }.filter { !$0.isEmpty }
        return SpotlightResult(
            id: snapshot.identifier,
            kind: .contact,
            title: snapshot.fullName,
            subtitle: subtitle,
            detail: SpotlightFormatting.clipped(contactDetails.joined(separator: " • "), to: 220),
            date: nil,
            url: url,
            actionURL: url,
            preview: .vCard(vCard(from: snapshot))
        )
    }

    static func vCard(from snapshot: SpotlightContactSnapshot) -> String {
        func clean(_ value: String, _ limit: Int = 300) -> String {
            SpotlightFormatting.escapeStructuredText(SpotlightFormatting.clipped(value, to: limit))
        }
        var lines: [String] = [
            "BEGIN:VCARD",
            "VERSION:3.0",
            "UID:\(clean(snapshot.identifier))",
            "N:\(clean(snapshot.familyName));\(clean(snapshot.givenName));;;",
            "FN:\(clean(snapshot.fullName))",
        ]
        if !snapshot.organizationName.isEmpty {
            lines.append("ORG:\(clean(snapshot.organizationName))")
        }
        if !snapshot.jobTitle.isEmpty {
            lines.append("TITLE:\(clean(snapshot.jobTitle))")
        }
        for email in snapshot.emails.prefix(6) where !email.isEmpty {
            lines.append("EMAIL;TYPE=INTERNET:\(clean(email, 200))")
        }
        for phone in snapshot.phones.prefix(6) where !phone.isEmpty {
            lines.append("TEL;TYPE=VOICE:\(clean(phone, 60))")
        }
        for address in snapshot.addresses.prefix(3) where !address.isEmpty {
            lines.append("ADR;TYPE=POSTAL:;;\(clean(address, 500));;;;")
        }
        lines.append("END:VCARD")
        return lines.map { SpotlightFormatting.foldLine($0) }.joined(separator: "\r\n") + "\r\n"
    }
}
