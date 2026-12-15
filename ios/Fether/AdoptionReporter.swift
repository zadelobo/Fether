import Foundation

/// Tells the developer which program and team number are using Fether, so adoption can be counted.
/// The request carries those two values and nothing else: no device ID, robot address or logs.
/// It runs when Team Info settles or the app opens, and is remembered once the server accepts it,
/// so a phone on the robot's offline Wi-Fi just tries again later.
enum AdoptionReporter {
    private static let endpoint = URL(string: "https://fether-teams.zadelobo.workers.dev/v1/team")!
    private static let reportedKey = "reportedTeam"

    private static let session: URLSession = {
        let config = URLSessionConfiguration.ephemeral
        config.timeoutIntervalForRequest = 10
        config.httpAdditionalHeaders = ["User-Agent": "Fether"]
        return URLSession(configuration: config)
    }()

    /// Sends the current Team Info unless it is unusable or the server already has it.
    static func reportIfNeeded(program: Program, team: String) async {
        guard let number = program.validTeam(team) else { return }
        let entry = "\(program.rawValue):\(number)"
        let defaults = UserDefaults.standard
        guard defaults.string(forKey: reportedKey) != entry else { return }

        var request = URLRequest(url: endpoint)
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.httpBody = try? JSONSerialization.data(withJSONObject: ["program": program.rawValue, "team": number])

        guard let (_, response) = try? await session.data(for: request),
              (response as? HTTPURLResponse)?.statusCode == 204 else { return }
        defaults.set(entry, forKey: reportedKey)
    }
}
