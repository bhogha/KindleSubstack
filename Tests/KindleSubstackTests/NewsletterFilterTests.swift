import XCTest
@testable import KindleSubstackCore

final class NewsletterFilterTests: XCTestCase {
    func testFiltersBlackFridayAndPercentageDiscountBlasts() {
        let blackFriday = NewsletterFilter.evaluate(
            subject: "Black Friday Special: 50% off Annual Subscriptions!",
            plainTextBody: "Upgrade to paid today and save 50% off for a limited time.",
            sender: "Writer <writer@substack.com>"
        )
        XCTAssertTrue(blackFriday.isPromotional)

        let discountBlast = NewsletterFilter.evaluate(
            subject: "Limited-time offer: Get 30% off",
            plainTextBody: "Claim your discount before midnight. Offer expires soon.",
            sender: "Writer <writer@substack.com>"
        )
        XCTAssertTrue(discountBlast.isPromotional)
    }

    func testKeepsLegitimateLongFormArticle() {
        let longArticle = Array(repeating: "This is an in-depth analysis of semiconductor supply chains and retail economics.", count: 45).joined(separator: " ")
        let result = NewsletterFilter.evaluate(
            subject: "How Retail Margins Work in Q4",
            plainTextBody: longArticle + " Even during Black Friday, logistics costs dominate.",
            sender: "Ben Thompson <stratechery@substack.com>"
        )
        XCTAssertFalse(result.isPromotional)
    }

    func testDetectsSupportedNewsletterPlatforms() {
        XCTAssertEqual(NewsletterFilter.detectPlatform(sender: "news@mail.beehiiv.com"), .beehiiv)
        XCTAssertEqual(NewsletterFilter.detectPlatform(headersText: "List-Id: <123.convertkit.com>"), .kit)
        XCTAssertEqual(NewsletterFilter.detectPlatform(rawHTML: "Powered by Ghost <a href='https://blog.ghost.io'>"), .ghost)
        XCTAssertEqual(NewsletterFilter.detectPlatform(sender: "hello@mlsend.com"), .mailerLite)
        XCTAssertEqual(NewsletterFilter.detectPlatform(rawHTML: "Made with Flodesk flodesk.com"), .flodesk)
        XCTAssertEqual(NewsletterFilter.detectPlatform(sender: "digest@buttondown.email"), .buttondown)
        XCTAssertEqual(NewsletterFilter.detectPlatform(headersText: "Return-Path: bounce@getresponse.com"), .getResponse)
    }

    func testFiltersEcommerceMarketingAndTransactionalEmails() {
        let cartPromo = NewsletterFilter.evaluate(
            subject: "You left items in your cart — Free shipping today!",
            plainTextBody: "Complete your checkout and enjoy free shipping. Shop now!",
            sender: "store@example.com",
            platform: .other,
            hasListHeaders: true
        )
        XCTAssertTrue(cartPromo.isPromotional)

        let receipt = NewsletterFilter.evaluate(
            subject: "Order Confirmation #98765",
            plainTextBody: "Thank you for your order.",
            sender: "orders@example.com",
            platform: .other,
            hasListHeaders: false
        )
        XCTAssertTrue(receipt.isPromotional)
    }
}
