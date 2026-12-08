import Testing
@testable import KumoneCore

struct LXCatalogPlatformTests {
    @Test func qishuiJoinsSearchWithoutChangingDiscoveryProviders() {
        let providers: [LXCatalogPlatform] = [.kw, .kg, .tx, .wy]
        #expect(LXCatalogPlatform.catalogueCases == [.aggregate] + providers + [.sd])
        #expect(LXCatalogPlatform.providerCases == providers + [.sd])
        #expect(LXCatalogPlatform.discoveryCases == providers)
        #expect(LXCatalogPlatform.aggregate.sourceID == nil)
        #expect(providers.compactMap(\.sourceID) == ["kw", "kg", "tx", "wy"])
        for retired in ["qs", "mg", "git"] {
            #expect(LXCatalogPlatform(rawValue: retired) == nil)
        }
    }
}
