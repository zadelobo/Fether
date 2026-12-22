/// The versions Fether was driven with on a physical robot, shown in Settings > About.
/// Mirrors `robot_tested` in tools/protocol-watch/baseline.json (a test compares them): change
/// both together, after a hardware test.
public enum TestedVersions {
    public static let driverStation = "2027.0.0-alpha-8"
    public static let systemcore = "2027.0.0-beta15"
    public static let wpilib = "2027.0.0-alpha-7"
}
