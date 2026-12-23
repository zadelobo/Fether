import XCTest
@testable import FetherCore

/// What Settings > About claims must be what the protocol watch records as tested on a robot.
final class TestedVersionsTests: XCTestCase {
    private struct Baseline: Decodable {
        let robot_tested: [String: String]
    }

    func testMatchesTheProtocolWatchBaseline() throws {
        var root = URL(fileURLWithPath: #filePath)
        for _ in 0..<6 { root.deleteLastPathComponent() } // FetherCoreTests/Tests/FetherCore/Packages/ios/<repo>
        let file = root.appendingPathComponent("tools/protocol-watch/baseline.json")
        let tested = try JSONDecoder().decode(Baseline.self, from: Data(contentsOf: file)).robot_tested

        XCTAssertEqual(tested["ds"], "v" + TestedVersions.driverStation)
        XCTAssertEqual(tested["wpilib"], "v" + TestedVersions.wpilib)
        // The image tag also ends in a build number: limelightosr-2027.1.0-beta-release-271.
        let image = try XCTUnwrap(tested["systemcore_beta"])
        XCTAssertTrue(image.hasPrefix("limelightosr-" + TestedVersions.systemcore + "-"), image)
    }
}
