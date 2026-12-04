// PhoneDrive robot-side reader. Drop the phonedrive/ folders into any 2027
// WPILib C++ project. No dependencies beyond WPILib's ntcore.
#pragma once

#include <atomic>
#include <cstdint>
#include <functional>
#include <string>
#include <string_view>

#include "wpi/nt/BooleanArrayTopic.hpp"
#include "wpi/nt/DoubleArrayTopic.hpp"
#include "wpi/nt/IntegerTopic.hpp"
#include "wpi/nt/NetworkTableInstance.hpp"
#include "wpi/nt/NetworkTableListener.hpp"
#include "wpi/nt/StringTopic.hpp"

namespace phonedrive {

/**
 * Reads driver input that the PhoneDrive iPhone app publishes over
 * NetworkTables, with the same surface as wpi::GenericHID so it can replace a
 * gamepad with a one-line change.
 *
 * Safety: if the phone's heartbeat has not changed for the staleness timeout
 * (250 ms by default), IsConnected() returns false and every axis and button
 * reads zero/false. Staleness is measured by robot-side receive time, so it
 * does not depend on how often robot code calls this class or on the phone's
 * clock.
 *
 * Axes: 0 leftX, 1 leftY, 2 rightX, 3 rightY, each -1 to 1. Y is negative when
 * the stick is pushed forward, matching XboxController::GetLeftY().
 * Buttons are numbered from 1 like GenericHID::GetRawButton().
 */
class PhoneController {
 public:
  static constexpr int kAxisCount = 4;
  static constexpr int kMaxButtons = 12;
  static constexpr int64_t kDefaultTimeoutMicros = 250'000;

  enum Axis { kLeftX = 0, kLeftY = 1, kRightX = 2, kRightY = 3 };

  /** Clock in microseconds; defaults to wpi::nt::Now() / 1000. Injectable for tests. */
  using Clock = std::function<int64_t()>;

  explicit PhoneController(
      wpi::nt::NetworkTableInstance inst =
          wpi::nt::NetworkTableInstance::GetDefault(),
      std::string_view prefix = "/PhoneDrive",
      int64_t timeoutMicros = kDefaultTimeoutMicros, Clock clock = nullptr);

  PhoneController(const PhoneController&) = delete;
  PhoneController& operator=(const PhoneController&) = delete;

  /** Axis value clamped to [-1, 1]; 0 if out of range, missing or stale. */
  double GetRawAxis(int axis) const;

  /** Button state, 1-based; false if out of range, missing or stale. */
  bool GetRawButton(int button) const;

  /** True while heartbeats arrive within the staleness timeout. */
  bool IsConnected() const;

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

 private:
  int64_t Now() const;

  wpi::nt::DoubleArraySubscriber m_axes;
  wpi::nt::BooleanArraySubscriber m_buttons;
  wpi::nt::IntegerSubscriber m_heartbeat;
  wpi::nt::StringSubscriber m_source;
  int64_t m_timeoutMicros;
  Clock m_clock;
  mutable std::atomic<int64_t> m_lastBeatMicros{-1};
  mutable std::atomic<int64_t> m_lastSeenBeat{0};
  // Declared last so it is destroyed first, before the state its callback touches.
  wpi::nt::NetworkTableListener m_listener;
};

}  // namespace phonedrive
