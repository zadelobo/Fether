#include "fether/FetherController.hpp"

#include <algorithm>
#include <cmath>
#include <string>
#include <utility>

#include "wpi/nt/ntcore_cpp.hpp"
#include "wpi/system/RobotController.hpp"

using namespace fether;

namespace {
std::string Topic(std::string_view prefix, std::string_view name) {
  std::string s{prefix};
  s += '/';
  s += name;
  return s;
}
}  // namespace

FetherController::FetherController(wpi::nt::NetworkTableInstance inst,
                                 std::string_view prefix,
                                 int64_t timeoutMicros, Clock clock)
    : m_axes{inst.GetDoubleArrayTopic(Topic(prefix, "axes")).Subscribe({})},
      m_buttons{
          inst.GetBooleanArrayTopic(Topic(prefix, "buttons")).Subscribe({})},
      m_pov{inst.GetIntegerTopic(Topic(prefix, "pov")).Subscribe(-1)},
      m_heartbeat{inst.GetIntegerTopic(Topic(prefix, "heartbeat"))
                      .Subscribe(0, {.periodic = 0.01, .keepDuplicates = true})},
      m_source{inst.GetStringTopic(Topic(prefix, "source")).Subscribe("")},
      m_mode{inst.GetStringTopic(Topic(prefix, "mode")).Subscribe("")},
      m_enabledSub{inst.GetBooleanTopic(Topic(prefix, "enabled")).Subscribe(false)},
      m_statePub{inst.GetStringTopic(Topic(prefix, "robot/state")).Publish()},
      m_logPub{inst.GetStringArrayTopic(Topic(prefix, "robot/log")).Publish()},
      m_batteryPub{inst.GetDoubleTopic(Topic(prefix, "robot/battery")).Publish()},
      m_timeoutMicros{timeoutMicros},
      m_clock{std::move(clock)},
      m_voltage{[] { return wpi::RobotController::GetBatteryVoltage().value(); }} {
  // Published once at construction; EvaluateState() only republishes on change.
  m_statePub.Set("disabled");

  // Stamp each heartbeat with robot-side receive time on the listener thread,
  // then re-evaluate enabled/mode so a mid-cycle phone update (or a
  // disconnect) is reflected promptly rather than waiting for the next poll.
  m_listener = wpi::nt::NetworkTableListener::CreateListener(
      m_heartbeat, wpi::nt::EventFlags::VALUE_ALL,
      [this](const wpi::nt::Event&) {
        m_lastSeenBeat.store(m_heartbeat.Get(), std::memory_order_relaxed);
        m_lastBeatMicros.store(Now(), std::memory_order_release);
        EvaluateState();
      });
}

void FetherController::SetBatteryVoltageSource(VoltageSource source) {
  std::lock_guard<std::mutex> lock(m_mutex);
  m_voltage = std::move(source);
  m_lastBatteryMicros = -1;
}

int64_t FetherController::Now() const {
  // wpi::nt::Now() counts nanoseconds as of WPILib 2027 (microseconds before).
  return m_clock ? m_clock() : wpi::nt::Now() / 1000;
}

int64_t FetherController::GetMicrosSinceHeartbeat() const {
  // Backstop for a missed listener event: a heartbeat value not seen yet is fresh now.
  int64_t beat = m_heartbeat.Get();
  if (m_lastSeenBeat.exchange(beat, std::memory_order_relaxed) != beat) {
    m_lastBeatMicros.store(Now(), std::memory_order_release);
  }
  int64_t last = m_lastBeatMicros.load(std::memory_order_acquire);
  return last < 0 ? -1 : Now() - last;
}

bool FetherController::IsConnectedRaw() const {
  int64_t since = GetMicrosSinceHeartbeat();
  return since >= 0 && since <= m_timeoutMicros;
}

bool FetherController::IsConnected() const {
  EvaluateState();
  std::lock_guard<std::mutex> lock(m_mutex);
  return m_cachedConnected;
}

void FetherController::EvaluateState() const {
  // Read NT state before taking the lock; the subscribers do their own
  // synchronization and reading them while holding m_mutex is unnecessary.
  bool connected = IsConnectedRaw();
  std::string mode;
  bool enabledRaw = false;
  if (connected) {
    mode = m_mode.Get();
    enabledRaw = m_enabledSub.Get();
  }

  std::lock_guard<std::mutex> lock(m_mutex);
  bool effectiveEnabled = connected && enabledRaw;
  std::string effectiveMode =
      (connected && (mode == "teleop" || mode == "auto")) ? mode : std::string{};

  if (connected != m_wasConnected) {
    AppendLogLocked(connected ? "info" : "warn",
                     connected ? "phone connected" : "phone lost");
    m_wasConnected = connected;
  }
  if (effectiveEnabled != m_wasEnabled) {
    AppendLogLocked("info", effectiveEnabled ? "enabled" : "disabled");
    m_wasEnabled = effectiveEnabled;
  }
  if (effectiveMode != m_lastMode) {
    AppendLogLocked("info", effectiveMode.empty()
                                 ? "mode cleared"
                                 : "mode changed to " + effectiveMode);
    m_lastMode = effectiveMode;
  }

  std::string state = !effectiveEnabled ? "disabled"
                     : effectiveMode == "teleop" ? "teleop"
                     : effectiveMode == "auto" ? "auto"
                     : "disabled";
  if (state != m_lastState) {
    m_statePub.Set(state);
    m_lastState = state;
  }

  // Battery, for the phone's status corner: only while a phone listens, at most twice a second.
  if (connected && m_voltage) {
    int64_t now = Now();
    if (m_lastBatteryMicros < 0 || now - m_lastBatteryMicros >= kBatteryPeriodMicros) {
      m_batteryPub.Set(std::round(m_voltage() * 100.0) / 100.0);
      m_lastBatteryMicros = now;
    }
  }

  m_cachedConnected = connected;
  m_cachedEnabled = effectiveEnabled;
  m_cachedMode = effectiveMode;
}

bool FetherController::IsEnabled() const {
  EvaluateState();
  std::lock_guard<std::mutex> lock(m_mutex);
  return m_cachedEnabled;
}

bool FetherController::IsTeleop() const {
  EvaluateState();
  std::lock_guard<std::mutex> lock(m_mutex);
  return m_cachedEnabled && m_cachedMode == "teleop";
}

bool FetherController::IsAutonomous() const {
  EvaluateState();
  std::lock_guard<std::mutex> lock(m_mutex);
  return m_cachedEnabled && m_cachedMode == "auto";
}

std::string FetherController::GetMode() const {
  EvaluateState();
  std::lock_guard<std::mutex> lock(m_mutex);
  return m_cachedMode;
}

double FetherController::GetRawAxis(int axis) const {
  EvaluateState();
  bool enabled;
  {
    std::lock_guard<std::mutex> lock(m_mutex);
    enabled = m_cachedEnabled;
  }
  if (axis < 0 || axis >= kAxisCount || !enabled) {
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

bool FetherController::GetRawButton(int button) const {
  EvaluateState();
  bool enabled;
  {
    std::lock_guard<std::mutex> lock(m_mutex);
    enabled = m_cachedEnabled;
  }
  if (button < 1 || button > kMaxButtons || !enabled) {
    return false;
  }
  auto buttons = m_buttons.Get();
  size_t index = static_cast<size_t>(button - 1);
  return index < buttons.size() && buttons[index] != 0;
}

int FetherController::GetPOV() const {
  EvaluateState();
  bool enabled;
  {
    std::lock_guard<std::mutex> lock(m_mutex);
    enabled = m_cachedEnabled;
  }
  if (!enabled) {
    return -1;
  }
  int64_t v = m_pov.Get();
  if (v < 0 || v > 315 || v % 45 != 0) {
    return -1;
  }
  return static_cast<int>(v);
}

int FetherController::GetButtonCount() const {
  EvaluateState();
  bool connected;
  {
    std::lock_guard<std::mutex> lock(m_mutex);
    connected = m_cachedConnected;
  }
  if (!connected) {
    return 0;
  }
  return static_cast<int>(
      std::min<size_t>(m_buttons.Get().size(), kMaxButtons));
}

std::string FetherController::GetSource() const {
  EvaluateState();
  std::lock_guard<std::mutex> lock(m_mutex);
  return m_cachedConnected ? m_source.Get() : std::string{};
}

int64_t FetherController::GetHeartbeat() const { return m_heartbeat.Get(); }

void FetherController::AppendLogLocked(std::string_view level,
                                       std::string_view text) const {
  std::string clean{text};
  std::replace(clean.begin(), clean.end(), '\t', ' ');
  std::replace(clean.begin(), clean.end(), '\n', ' ');
  std::string entry = std::to_string(++m_seq) + "\t" + std::string(level) + "\t" + clean;
  m_log.push_back(std::move(entry));
  if (m_log.size() > kMaxLogEntries) {
    m_log.erase(m_log.begin());
  }
  m_logPub.Set(m_log);
}

void FetherController::LogAt(std::string_view level, std::string_view text) const {
  std::lock_guard<std::mutex> lock(m_mutex);
  AppendLogLocked(level, text);
}

void FetherController::LogDebug(std::string_view text) const { LogAt("debug", text); }
void FetherController::LogInfo(std::string_view text) const { LogAt("info", text); }
void FetherController::LogWarn(std::string_view text) const { LogAt("warn", text); }
void FetherController::LogError(std::string_view text) const { LogAt("error", text); }
