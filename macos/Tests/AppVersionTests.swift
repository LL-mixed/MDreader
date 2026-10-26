import XCTest

final class AppVersionTests: XCTestCase {
    func testBuiltAppVersionMatchesProjectSettings() throws {
        let projectURL = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .appendingPathComponent("project.yml")
        let project = try String(contentsOf: projectURL, encoding: .utf8)
        for (setting, key) in [
            ("MARKETING_VERSION", "CFBundleShortVersionString"),
            ("CURRENT_PROJECT_VERSION", "CFBundleVersion")
        ] {
            let pattern = #"(?m)^\s*"# + setting + #":\s*"([^"]+)"\s*$"#
            let expression = try NSRegularExpression(pattern: pattern)
            let match = try XCTUnwrap(expression.firstMatch(
                in: project, range: NSRange(project.startIndex..., in: project)
            ))
            let range = try XCTUnwrap(Range(match.range(at: 1), in: project))
            let expected = String(project[range])
            XCTAssertEqual(Bundle.main.object(forInfoDictionaryKey: key) as? String, expected,
                           "The built app must use \(setting) from project.yml")
        }
    }
}
