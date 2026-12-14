import XCTest
@testable import KumoneCore

@MainActor
final class LXSourceExportTests: XCTestCase {
    func testLargeNumericMetadataDoesNotOverflow() throws {
        let json = #"{"id":1e100,"name":"Large","script":"module.exports = { async musicUrl() {} }"}"#
        let source = try LXSourceStore.shared.decodeSourceData(Data(json.utf8), suggestedName: "LX")
        XCTAssertEqual(Double(source.id), 1e100)
    }

    func testUpdatingAHeaderScriptKeepsTheInstalledIdentity() throws {
        let store = LXSourceStore.shared
        let old = try store.decodeSourceData(Data("// @name Original\n// @version 1\nmodule.exports = { async musicUrl() {} }".utf8), suggestedName: "LX")
        let new = try store.decodeSourceData(Data("// @name Renamed\n// @version 2\nmodule.exports = { async musicUrl() {} }".utf8),
                                            suggestedName: "LX", sourceURL: "https://example.com/source.js")
        let updated = LXSourceStore.updatedSource(old, using: new)
        XCTAssertEqual(updated.id, old.id)
        XCTAssertEqual(updated.name, "Renamed")
        XCTAssertEqual(updated.version, "2")
        XCTAssertEqual(updated.sourceURL, "https://example.com/source.js")
    }

    func testExportEncodesCompleteReimportableSourceDescriptor() throws {
        let source = LXSourceStore.Source(
            id: "source-export-test",
            name: "测试音源",
            description: "Source description",
            version: "1.2",
            author: "iMusic",
            homepage: "https://example.com",
            script: "module.exports = { async musicUrl() {} }",
            sourceURL: "https://example.com/source.js"
        )

        let data = try LXSourceStore.shared.exportData(source)
        let decoded = try LXSourceStore.shared.decodeSourceData(
            data,
            suggestedName: "Fallback name"
        )

        XCTAssertEqual(decoded, source)
        let object = try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: Any])
        XCTAssertEqual(object["script"] as? String, source.script)
        XCTAssertEqual(object["sourceURL"] as? String, source.sourceURL)
    }
}
