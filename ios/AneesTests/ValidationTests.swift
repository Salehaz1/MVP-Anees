import XCTest
@testable import Anees

final class ValidationTests: XCTestCase {

    // MARK: - Email

    func testEmailRejectsMalformedAddresses() {
        let invalid = [
            "", "   ", "sara.anees.app", "sara@anees", "@anees.app",
            "a@b@c.com", "sa ra@anees.app", "sara@anees.a", "sara@anees.12",
            "sara@.app", "sara@anees..app"
        ]
        for value in invalid {
            XCTAssertNotNil(Validation.email(value), "\"\(value)\" should be rejected")
        }
    }

    func testEmailAcceptsRealAddresses() {
        let valid = [
            "sara@anees.app",
            "sara+kids@anees.app",
            "sara.alenazi@mail.anees.app",
            "s@a.co"
        ]
        for value in valid {
            XCTAssertNil(Validation.email(value), "\"\(value)\" should be accepted")
        }
    }

    func testEmailTrimsSurroundingWhitespace() {
        XCTAssertNil(Validation.email("  sara@anees.app  "))
    }

    // MARK: - Password

    func testPasswordEnforcesMinimumLength() {
        XCTAssertNotNil(Validation.password(""))
        XCTAssertNotNil(Validation.password(String(repeating: "a", count: Validation.minimumPasswordLength - 1)))
        XCTAssertNil(Validation.password(String(repeating: "a", count: Validation.minimumPasswordLength)))
    }

    func testPasswordConfirmationMustMatchExactly() {
        XCTAssertNotNil(Validation.passwordConfirmation("", matches: "anees1234"))
        XCTAssertNotNil(Validation.passwordConfirmation("anees123", matches: "anees1234"))
        XCTAssertNotNil(Validation.passwordConfirmation("ANEES1234", matches: "anees1234"))
        XCTAssertNil(Validation.passwordConfirmation("anees1234", matches: "anees1234"))
    }

    // MARK: - Names and age

    func testNameRejectsEmptyAndTooShort() {
        XCTAssertNotNil(Validation.name(""))
        XCTAssertNotNil(Validation.name("   "))
        XCTAssertNotNil(Validation.name("س"))
        XCTAssertNil(Validation.name("سارة"))
    }

    func testChildAgeIsConstrainedToTheContentRange() {
        XCTAssertNotNil(Validation.childAge(5))
        XCTAssertNotNil(Validation.childAge(12))
        for age in NewChildDraft.ageRange {
            XCTAssertNil(Validation.childAge(age), "age \(age) should be accepted")
        }
    }

    // MARK: - Messages

    /// Every message a parent can see must be in Arabic. An English fallback
    /// leaking through is a visible defect in an Arabic-only product.
    func testAllMessagesAreArabic() {
        let messages = [
            Validation.email(""), Validation.email("bad"),
            Validation.password(""), Validation.password("abc"),
            Validation.passwordConfirmation("a", matches: "b"),
            Validation.name(""), Validation.childName(""),
            Validation.childAge(3)
        ].compactMap { $0 }

        XCTAssertFalse(messages.isEmpty)
        for message in messages {
            XCTAssertTrue(
                message.unicodeScalars.contains { (0x0600...0x06FF).contains($0.value) },
                "not Arabic: \(message)"
            )
        }
    }
}
