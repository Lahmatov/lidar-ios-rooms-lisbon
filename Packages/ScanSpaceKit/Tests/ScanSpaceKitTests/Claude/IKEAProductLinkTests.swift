import Foundation
import Testing
@testable import ScanSpaceKit

@Suite("IKEAProductLink")
struct IKEAProductLinkTests {
    @Test("https links on ikea.com or its subdomains are accepted", arguments: [
        "https://www.ikea.com/pt/en/p/kivik-3-seat-sofa-tibbleby-beige-grey-s69440591/",
        "https://ikea.com/pt/pt/p/billy-estante-branco-00263850/",
        "https://WWW.IKEA.COM/pt/en/p/x-00263850/",
        "https://www.ikea.com:443/pt/en/p/x/",
        "https://www.ikea.com/pt/en/p/x/?variant=1",
    ])
    func accepted(link: String) throws {
        let url = try #require(IKEAProductLink.validated(string: link))

        #expect(url.scheme == "https")
        #expect(IKEAProductLink.isAllowedHost(url.host() ?? ""))
    }

    @Test("rejects other schemes, look-alike hosts, credentials, odd ports and junk", arguments: [
        "http://www.ikea.com/pt/en/p/x/",
        "https://evilikea.com/p/x/",
        "https://ikea.com.evil.example/p/x/",
        "https://www.ikea.co/p/x/",
        "https://www.ikea.com./p/x/",
        "ftp://ikea.com/p/x/",
        "https://user:pass@www.ikea.com/p/x/",
        "https://www.ikea.com:8443/p/x/",
        "https://192.168.0.1/p/x/",
        "javascript:alert(1)",
        "file:///etc/passwd",
        "www.ikea.com/pt/en/p/x/",
        "not a link",
        "",
    ])
    func rejected(link: String) {
        #expect(IKEAProductLink.validated(string: link) == nil)
    }

    @Test("the fragment is stripped, the query kept, whitespace trimmed")
    func normalised() throws {
        let url = try #require(IKEAProductLink.validated(string: "  https://www.ikea.com/pt/en/p/x/?a=1#reviews \n"))

        #expect(url.absoluteString == "https://www.ikea.com/pt/en/p/x/?a=1")
    }

    @Test("absurdly long links are rejected")
    func tooLong() {
        let long = "https://www.ikea.com/" + String(repeating: "a", count: IKEAProductLink.maxLength)

        #expect(IKEAProductLink.validated(string: long) == nil)
    }

    @Test("host check is exact on labels")
    func hostCheck() {
        #expect(IKEAProductLink.isAllowedHost("ikea.com"))
        #expect(IKEAProductLink.isAllowedHost("www.ikea.com"))
        #expect(IKEAProductLink.isAllowedHost("WWW.IKEA.COM"))
        #expect(!IKEAProductLink.isAllowedHost("notikea.com"))
        #expect(!IKEAProductLink.isAllowedHost("ikea.com.example"))
        #expect(!IKEAProductLink.isAllowedHost(".ikea.com"))
        #expect(!IKEAProductLink.isAllowedHost(""))
        #expect(IKEAProductLink.allowedDomains == ["ikea.com"])
    }
}
