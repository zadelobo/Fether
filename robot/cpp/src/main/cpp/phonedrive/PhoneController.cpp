#include "phonedrive/PhoneController.hpp"

#include <algorithm>
#include <cmath>
#include <string>
#include <utility>

#include "wpi/nt/ntcore_cpp.hpp"

using namespace phonedrive;

namespace {
std::string Topic(std::string_view prefix, std::string_view name) {
  std::string s{prefix};
  s += '/';
  s += name;
  return s;
}
}  // namespace

PhoneController::PhoneController(wpi::nt::NetworkTableInstance inst,
                                 std::string_view prefix,
                                 int64_t timeoutMicros, Clock clock)
    : m_axes{inst.GetDoubleArrayTopic(Topic(prefix, "axes")).Subscribe({})},
      m_buttons{
          inst.GetBooleanArrayTopic(Topic(prefix, "buttons")).Subscribe({})},
      m_heartbeat{inst.GetIntegerTopic(Topic(prefix, "heartbeat"))
                      .Subscribe(0, {.periodic = 0.01, .keepDuplicates = true})},
      m_source{inst.GetStringTopic(Topic(prefix, "source")).Subscribe("")},
      m_timeoutMicros{timeoutMicros},
      m_clock{std::move(clock)} {
  // Stamp each heartbeat with robot-side receive time on the listener thread.
  m_listener = wpi::nt::NetworkTableListener::CreateListener(
      m_heartbeat, wpi::nt::EventFlags::VALUE_ALL,
      [this](const wpi::nt::Event&) {
        m_lastSeenBeat.store(m_heartbeat.Get(), std::memory_order_relaxed);
        m_lastBeatMicros.store(Now(), std::memory_order_release);
      });
}

int64_t PhoneController::Now() const {
  // wpi::nt::Now() counts nanoseconds as of WPILib 2027 (microseconds before).
  return m_clock ? m_clock() : wpi::nt::Now() / 1000;
}

int64_t PhoneController::GetMicrosSinceHeartbeat() const {
  // Backstop for a missed listener event: a heartbeat value not seen yet is fresh now.
  int64_t beat = m_heartbeat.Get();
  if (m_lastSeenBeat.exchange(beat, std::memory_order_relaxed) != beat) {
    m_lastBeatMicros.store(Now(), std::memory_order_release);
  }
  int64_t last = m_lastBeatMicros.load(std::memory_order_acquire);
  return last < 0 ? -1 : Now() - last;
}

bool PhoneController::IsConnected() const {
  int64_t since = GetMicrosSinceHeartbeat();
  return since >= 0 && since <= m_timeoutMicros;
}

double PhoneController::GetRawAxis(int axis) const {
  if (axis < 0 || axis >= kAxisCount || !IsConnected()) {
    return 0.0;
  }
  auto axes = m_axes.Get();
  if (static_cast<size_t>(axis) >= axes.size()) {
    return 0.0;
  }
  double v = axes[axis];
  if (!std::isfinite(v)) {
    return 0.0;
  }
  return std::clamp(v, -1.0, 1.0);
}

bool PhoneController::GetRawButton(int button) const {
  if (button < 1 || button > kMaxButtons || !IsConnected()) {
    return false;
  }
  auto buttons = m_buttons.Get();
  size_t index = static_cast<size_t>(button - 1);
  return index < buttons.size() && buttons[index] != 0;
}

int PhoneController::GetButtonCount() const {
  if (!IsConnected()) {
    return 0;
  }
  return static_cast<int>(
      std::min<size_t>(m_buttons.Get().size(), kMaxButtons));
}

std::string PhoneController::GetSource() const {
  return IsConnected() ? m_source.Get() : std::string{};
}

int64_t PhoneController::GetHeartbeat() const { return m_heartbeat.Get(); }
