// Fether robot-side reader. Drop the fether/ folders into any 2027
// WPILib C++ project. No dependencies beyond WPILib's ntcore.
#pragma once

#include <atomic>
#include <cstdint>
#include <functional>
#include <mutex>
#include <string>
#include <string_view>
#include <vector>

#include "wpi/nt/BooleanArrayTopic.hpp"
#include "wpi/nt/BooleanTopic.hpp"
#include "wpi/nt/DoubleArrayTopic.hpp"
#include "wpi/nt/DoubleTopic.hpp"
#include "wpi/nt/IntegerTopic.hpp"
#include "wpi/nt/NetworkTableInstance.hpp"
#include "wpi/nt/NetworkTableListener.hpp"
#include "wpi/nt/StringArrayTopic.hpp"
#include "wpi/nt/StringTopic.hpp"

namespace fether {

/**
 * Reads driver input that the Fether iPhone app publishes over
 * NetworkTables, with the same surface as wpi::GenericHID so it can replace a
 * gamepad with a one-line change.
 *
 * Safety: if the phone's heartbeat has not changed for the staleness timeout
 * (250 ms by default), IsConnected() returns false and every axis and button
 * reads zero/false. Staleness is measured by robot-side receive time, so it
 * does not depend on how often robot code calls this class or on the phone's
 * clock.
 *
 * Enable / mode: WPILib's real Driver Station enable cannot be used here (the
 * Systemcore DS protocol is not public), so the phone publishes its own
 * enabled/mode topics and this class derives the state the robot should
 * honor. IsEnabled() requires a connected phone and the enabled topic true.
 * Disabling (on the phone, or by disconnecting/going stale) is the only way
 * to stop the robot. GetRawAxis/GetRawButton (and the GetLeftX/GetRightY
 * helpers) read zero/false unless IsEnabled(); GetButtonCount/GetSource stay
 * gated on IsConnected() only, same as before.
 *
 * The derived state is echoed back to the phone on /<prefix>/robot/state,
 * and LogDebug/LogInfo/LogWarn/LogError (plus the class's own transition
 * logging) publish a ring buffer of the newest 50 entries on
 * /<prefix>/robot/log.
 *
 * Axes: 0 leftX, 1 leftY, 2 rightX, 3 rightY, each -1 to 1. Y is negative when
 * the stick is pushed forward, matching XboxController::GetLeftY().
 * Buttons are numbered from 1 like GenericHID::GetRawButton().
 */
class FetherController {
 public:
  static constexpr int kAxisCount = 4;
  static constexpr int kMaxButtons = 12;
  static constexpr int64_t kDefaultTimeoutMicros = 250'000;
  /** robot/battery is republished at most this often. */
  static constexpr int64_t kBatteryPeriodMicros = 500'000;
  /** Ring buffer capacity for /<prefix>/robot/log. */
  static constexpr size_t kMaxLogEntries = 50;

  enum Axis { kLeftX = 0, kLeftY = 1, kRightX = 2, kRightY = 3 };

  /** Clock in microseconds; defaults to wpi::nt::Now() / 1000. Injectable for tests. */
  using Clock = std::function<int64_t()>;

  explicit FetherController(
      wpi::nt::NetworkTableInstance inst =
          wpi::nt::NetworkTableInstance::GetDefault(),
      std::string_view prefix = "/Fether",
      int64_t timeoutMicros = kDefaultTimeoutMicros, Clock clock = nullptr);

  FetherController(const FetherController&) = delete;
  FetherController& operator=(const FetherController&) = delete;

  /** Axis value clamped to [-1, 1]; 0 if out of range or not IsEnabled(). */
  double GetRawAxis(int axis) const;

  /** Button state, 1-based; false if out of range or not IsEnabled(). */
  bool GetRawButton(int button) const;

  /**
   * D-pad as a WPILib POV angle: 0 up, 90 right, 180 down, 270 left, diagonals
   * in between (45, 135, ...). -1 when released or not IsEnabled().
   */
  int GetPOV() const;

  /** True while heartbeats arrive within the staleness timeout. */
  bool IsConnected() const;

  /** True while connected and the phone's enabled topic is true. */
  bool IsEnabled() const;

  /** IsEnabled() && the phone is requesting teleop mode. */
  bool IsTeleop() const;

  /** IsEnabled() && the phone is requesting auto mode. */
  bool IsAutonomous() const;

  /** Raw requested mode when connected: "teleop", "auto", or "" otherwise. */
  std::string GetMode() const;

  double GetLeftX() const { return GetRawAxis(kLeftX); }
  double GetLeftY() const { return GetRawAxis(kLeftY); }
  double GetRightX() const { return GetRawAxis(kRightX); }
  double GetRightY() const { return GetRawAxis(kRightY); }

  /** Buttons in the phone's current layout (12 for a game controller). */
  int GetButtonCount() const;

  /** "touch" or "gamepad"; empty if not connected. */
  std::string GetSource() const;

  /** Last heartbeat value received (0 before the first). */
  int64_t GetHeartbeat() const;

  /** Microseconds since the last heartbeat, or -1 if none has arrived. */
  int64_t GetMicrosSinceHeartbeat() const;

  /** Volts; defaults to wpi::RobotController::GetBatteryVoltage(). */
  using VoltageSource = std::function<double()>;

  /**
   * Replaces the battery reading published on /<prefix>/robot/battery (for
   * tests, or a robot that measures voltage elsewhere). nullptr stops publishing.
   */
  void SetBatteryVoltageSource(VoltageSource source);

  /** Appends "<seq>\t<level>\t<text>" to the log ring buffer and republishes it. */
  void LogDebug(std::string_view text) const;
  void LogInfo(std::string_view text) const;
  void LogWarn(std::string_view text) const;
  void LogError(std::string_view text) const;

 private:
  int64_t Now() const;
  bool IsConnectedRaw() const;

  /**
   * Evaluates connected/enabled/mode once, republishes /robot/state on change,
   * and logs each transition once. Idempotent: calling it again without any
   * underlying change does nothing further. Mutex-guarded so it can run from
   * the heartbeat listener thread and from robot code polling the public
   * getters below.
   */
  void EvaluateState() const;

  /** Appends a ring-buffer entry and republishes. Caller must hold m_mutex. */
  void AppendLogLocked(std::string_view level, std::string_view text) const;

  void LogAt(std::string_view level, std::string_view text) const;

  wpi::nt::DoubleArraySubscriber m_axes;
  wpi::nt::BooleanArraySubscriber m_buttons;
  wpi::nt::IntegerSubscriber m_pov;
  wpi::nt::IntegerSubscriber m_heartbeat;
  wpi::nt::StringSubscriber m_source;
  wpi::nt::StringSubscriber m_mode;
  wpi::nt::BooleanSubscriber m_enabledSub;
  mutable wpi::nt::StringPublisher m_statePub;
  mutable wpi::nt::StringArrayPublisher m_logPub;
  mutable wpi::nt::DoublePublisher m_batteryPub;
  int64_t m_timeoutMicros;
  Clock m_clock;
  mutable std::atomic<int64_t> m_lastBeatMicros{-1};
  mutable std::atomic<int64_t> m_lastSeenBeat{0};

  mutable std::mutex m_mutex;
  // Previously observed values, used to detect and log each transition exactly once.
  mutable bool m_wasConnected = false;
  mutable bool m_wasEnabled = false;
  mutable std::string m_lastMode;
  mutable std::string m_lastState{"disabled"};
  // Cached results of the last EvaluateState(), read by the public getters.
  mutable bool m_cachedConnected = false;
  mutable bool m_cachedEnabled = false;
  mutable std::string m_cachedMode;
  VoltageSource m_voltage;
  // When robot/battery was last published; -1 before the first.
  mutable int64_t m_lastBatteryMicros = -1;
  mutable std::vector<std::string> m_log;
  mutable uint64_t m_seq = 0;

  // Declared last so it is destroyed first, before the state its callback touches.
  wpi::nt::NetworkTableListener m_listener;
};

}  // namespace fether
