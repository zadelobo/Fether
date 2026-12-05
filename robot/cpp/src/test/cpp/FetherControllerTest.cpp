#include <atomic>
#include <chrono>
#include <thread>
#include <vector>

#include <catch2/catch_test_macros.hpp>

#include "fether/FetherController.hpp"
#include "wpi/nt/BooleanArrayTopic.hpp"
#include "wpi/nt/BooleanTopic.hpp"
#include "wpi/nt/DoubleArrayTopic.hpp"
#include "wpi/nt/IntegerTopic.hpp"
#include "wpi/nt/NetworkTableInstance.hpp"
#include "wpi/nt/StringArrayTopic.hpp"
#include "wpi/nt/StringTopic.hpp"

using fether::FetherController;

namespace {

// Stands in for the phone, publishing on a private NT instance.
struct FakePhone {
  explicit FakePhone(wpi::nt::NetworkTableInstance inst)
      : axes{inst.GetDoubleArrayTopic("/Fether/axes").Publish()},
        buttons{inst.GetBooleanArrayTopic("/Fether/buttons").Publish()},
        heartbeat{inst.GetIntegerTopic("/Fether/heartbeat").Publish()},
        source{inst.GetStringTopic("/Fether/source").Publish()},
        mode{inst.GetStringTopic("/Fether/mode").Publish()},
        enabled{inst.GetBooleanTopic("/Fether/enabled").Publish()},
        estop{inst.GetBooleanTopic("/Fether/estop").Publish()} {}

  void Send(std::vector<double> a, std::vector<int> b) {
    axes.Set(a);
    buttons.Set(b);
    heartbeat.Set(++beat);
  }

  wpi::nt::DoubleArrayPublisher axes;
  wpi::nt::BooleanArrayPublisher buttons;
  wpi::nt::IntegerPublisher heartbeat;
  wpi::nt::StringPublisher source;
  wpi::nt::StringPublisher mode;
  wpi::nt::BooleanPublisher enabled;
  wpi::nt::BooleanPublisher estop;
  int64_t beat = 0;
};

struct Fixture {
  Fixture()
      : inst{wpi::nt::NetworkTableInstance::Create()},
        phone{inst},
        controller{inst, "/Fether", FetherController::kDefaultTimeoutMicros,
                   [this] { return now.load(); }},
        state{inst.GetStringTopic("/Fether/robot/state").Subscribe("")},
        log{inst.GetStringArrayTopic("/Fether/robot/log").Subscribe({})} {}
  ~Fixture() { wpi::nt::NetworkTableInstance::Destroy(inst); }

  // The clock is frozen while waiting, so a stamp from this send reads as 0 µs old.
  // The echo is published when the listener fires or a getter runs, so give the
  // new values a moment to arrive and poll a getter like robot code would.
  bool WaitState(const std::string& expected) {
    for (int i = 0; i < 400; ++i) {
      (void)controller.IsEnabled();
      if (state.Get() == expected) return true;
      std::this_thread::sleep_for(std::chrono::milliseconds(5));
    }
    return false;
  }

  void SendAndWait(std::vector<double> a, std::vector<int> b) {
    now += 1;  // any earlier stamp now reads as >= 1 µs old
    phone.Send(std::move(a), std::move(b));
    bool landed = false;
    for (int i = 0; i < 400 && !landed; ++i) {
      landed = controller.GetHeartbeat() == phone.beat &&
               controller.GetMicrosSinceHeartbeat() == 0;
      if (!landed) std::this_thread::sleep_for(std::chrono::milliseconds(5));
    }
    REQUIRE(landed);
    // Let the listener thread finish stamping this heartbeat. With a fake clock, a late
    // stamp after the test advances `now` would look like a fresh heartbeat.
    std::this_thread::sleep_for(std::chrono::milliseconds(50));
  }

  std::atomic<int64_t> now{1'000'000};
  wpi::nt::NetworkTableInstance inst;
  FakePhone phone;
  FetherController controller;
  wpi::nt::StringSubscriber state;
  wpi::nt::StringArraySubscriber log;
};

}  // namespace

TEST_CASE("No phone reads disconnected and zero") {
  Fixture f;
  CHECK_FALSE(f.controller.IsConnected());
  CHECK(f.controller.GetRawAxis(0) == 0.0);
  CHECK_FALSE(f.controller.GetRawButton(1));
  CHECK(f.controller.GetMicrosSinceHeartbeat() == -1);
  CHECK(f.controller.GetSource().empty());
}

TEST_CASE("Fresh input still reads zero/false until the phone is enabled") {
  Fixture f;
  f.phone.source.Set("touch");
  f.SendAndWait({0.25, -0.5, 1.0, -1.0}, {1, 0, 1});
  CHECK(f.controller.IsConnected());
  CHECK_FALSE(f.controller.IsEnabled());
  // Axes/buttons are gated on enabled now, unlike the connected-only legacy behavior.
  CHECK(f.controller.GetLeftX() == 0.0);
  CHECK_FALSE(f.controller.GetRawButton(1));
  // GetButtonCount/GetSource keep their connected-only behavior.
  CHECK(f.controller.GetButtonCount() == 3);
  CHECK(f.controller.GetSource() == "touch");

  f.phone.enabled.Set(true);
  f.SendAndWait({0.25, -0.5, 1.0, -1.0}, {1, 0, 1});
  CHECK(f.controller.IsEnabled());
  CHECK(f.controller.GetLeftX() == 0.25);
  CHECK(f.controller.GetLeftY() == -0.5);
  CHECK(f.controller.GetRightX() == 1.0);
  CHECK(f.controller.GetRightY() == -1.0);
  CHECK(f.controller.GetRawButton(1));
  CHECK_FALSE(f.controller.GetRawButton(2));
  CHECK(f.controller.GetRawButton(3));
}

TEST_CASE("Missing enabled topic means disabled, a safe default") {
  Fixture f;
  f.SendAndWait({1, 1, 1, 1}, {1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1});
  CHECK(f.controller.IsConnected());
  CHECK_FALSE(f.controller.IsEnabled());
  CHECK(f.controller.GetMode().empty());
  CHECK(f.controller.GetRawAxis(0) == 0.0);
  CHECK_FALSE(f.controller.GetRawButton(1));
}

TEST_CASE("Out-of-range indexes and short arrays read zero, never throw") {
  Fixture f;
  f.phone.enabled.Set(true);
  f.SendAndWait({0.5}, {1});
  CHECK(f.controller.GetRawAxis(0) == 0.5);
  CHECK(f.controller.GetRawAxis(1) == 0.0);
  CHECK(f.controller.GetRawAxis(-1) == 0.0);
  CHECK(f.controller.GetRawAxis(4) == 0.0);
  CHECK_FALSE(f.controller.GetRawButton(0));
  CHECK_FALSE(f.controller.GetRawButton(2));
  CHECK_FALSE(f.controller.GetRawButton(13));
}

TEST_CASE("Axes clamp to [-1, 1]") {
  Fixture f;
  f.phone.enabled.Set(true);
  f.SendAndWait({3.0, -7.0, 0.0, 0.0}, {});
  CHECK(f.controller.GetRawAxis(0) == 1.0);
  CHECK(f.controller.GetRawAxis(1) == -1.0);
}

TEST_CASE("Watchdog zeros everything 250 ms after the last heartbeat") {
  Fixture f;
  f.phone.enabled.Set(true);
  f.SendAndWait({0.8, 0.8, 0.8, 0.8}, {1, 1});
  f.now += 250'000;
  CHECK(f.controller.IsConnected());
  CHECK(f.controller.GetLeftX() == 0.8);

  f.now += 1;  // 250.001 ms
  CHECK_FALSE(f.controller.IsConnected());
  for (int i = 0; i < 4; ++i) {
    CHECK(f.controller.GetRawAxis(i) == 0.0);
  }
  CHECK_FALSE(f.controller.GetRawButton(1));
  CHECK(f.controller.GetButtonCount() == 0);

  // A new heartbeat restores input.
  f.SendAndWait({0.1, 0, 0, 0}, {0, 0});
  CHECK(f.controller.IsConnected());
  CHECK(f.controller.GetLeftX() == 0.1);
}

TEST_CASE("Unchanged axes without new heartbeats still go stale") {
  Fixture f;
  f.phone.enabled.Set(true);
  f.SendAndWait({0.6, 0, 0, 0}, {});
  // The phone app dies: axes stay published at 0.6 but no heartbeat arrives.
  f.phone.axes.Set(std::vector<double>{0.6, 0, 0, 0});
  f.now += 300'000;
  CHECK(f.controller.GetLeftX() == 0.0);
}

TEST_CASE("Real clock: connected after a heartbeat, stale 250 ms later") {
  // Guards the clock units (wpi::nt::Now() is nanoseconds in 2027).
  auto inst = wpi::nt::NetworkTableInstance::Create();
  {
    FakePhone phone{inst};
    FetherController controller{inst};
    phone.enabled.Set(true);
    phone.Send({0.5, 0, 0, 0}, {1});
    bool connected = false;
    for (int i = 0; i < 100 && !connected; ++i) {
      std::this_thread::sleep_for(std::chrono::milliseconds(5));
      connected = controller.IsConnected();
    }
    REQUIRE(connected);
    CHECK(controller.GetLeftX() == 0.5);
    CHECK(controller.GetMicrosSinceHeartbeat() < 200'000);

    std::this_thread::sleep_for(std::chrono::milliseconds(300));
    CHECK_FALSE(controller.IsConnected());
    CHECK(controller.GetLeftX() == 0.0);
  }
  wpi::nt::NetworkTableInstance::Destroy(inst);
}

TEST_CASE("Estop latches on a fresh true and survives staleness; only a fresh false clears it") {
  Fixture f;
  f.phone.enabled.Set(true);
  f.phone.mode.Set("teleop");
  f.SendAndWait({0.5, 0, 0, 0}, {});
  CHECK(f.controller.IsEnabled());
  CHECK_FALSE(f.controller.IsEstopped());

  f.phone.estop.Set(true);
  f.SendAndWait({0.5, 0, 0, 0}, {});
  CHECK(f.controller.IsEstopped());
  CHECK_FALSE(f.controller.IsEnabled());
  CHECK(f.controller.GetRawAxis(0) == 0.0);

  // The phone goes stale while latched; the latch must survive.
  f.now += 300'000;
  CHECK_FALSE(f.controller.IsConnected());
  CHECK(f.controller.IsEstopped());

  // A fresh update that still reports estop=true keeps it latched.
  f.phone.estop.Set(true);
  f.SendAndWait({0.5, 0, 0, 0}, {});
  CHECK(f.controller.IsEstopped());

  // Only a fresh, connected false clears the latch.
  f.phone.estop.Set(false);
  f.SendAndWait({0.5, 0, 0, 0}, {});
  CHECK_FALSE(f.controller.IsEstopped());
  CHECK(f.controller.IsEnabled());
  CHECK(f.controller.GetRawAxis(0) == 0.5);
}

TEST_CASE("Estop clears on disconnect is not enough; it needs a fresh connected false") {
  Fixture f;
  f.phone.enabled.Set(true);
  f.phone.estop.Set(true);
  f.SendAndWait({0, 0, 0, 0}, {});
  CHECK(f.controller.IsEstopped());

  // Reconnecting without changing estop keeps it latched.
  f.now += 300'000;
  CHECK_FALSE(f.controller.IsConnected());
  f.SendAndWait({0, 0, 0, 0}, {});
  CHECK(f.controller.IsConnected());
  CHECK(f.controller.IsEstopped());
}

TEST_CASE("Mode selects IsTeleop/IsAutonomous, both gated on enabled") {
  Fixture f;
  f.phone.mode.Set("teleop");
  f.SendAndWait({0, 0, 0, 0}, {});
  CHECK(f.controller.GetMode() == "teleop");
  CHECK_FALSE(f.controller.IsTeleop());  // not enabled yet

  f.phone.enabled.Set(true);
  f.SendAndWait({0, 0, 0, 0}, {});
  CHECK(f.controller.IsTeleop());
  CHECK_FALSE(f.controller.IsAutonomous());

  f.phone.mode.Set("auto");
  f.SendAndWait({0, 0, 0, 0}, {});
  CHECK(f.controller.IsAutonomous());
  CHECK_FALSE(f.controller.IsTeleop());

  f.phone.mode.Set("garbage");
  f.SendAndWait({0, 0, 0, 0}, {});
  CHECK(f.controller.GetMode().empty());
  CHECK_FALSE(f.controller.IsTeleop());
  CHECK_FALSE(f.controller.IsAutonomous());
}

TEST_CASE("Log ring buffer formats entries, caps at 50, and keeps a rising sequence") {
  Fixture f;
  f.controller.LogInfo("hello world");
  auto entries = f.log.Get();
  REQUIRE(entries.size() == 1);
  CHECK(entries.back() == "1\tinfo\thello world");

  f.controller.LogError("line\nwith\ttabs");
  entries = f.log.Get();
  REQUIRE(entries.size() == 2);
  CHECK(entries.back() == "2\terror\tline with tabs");

  for (int i = 0; i < 60; ++i) {
    f.controller.LogDebug("filler");
  }
  entries = f.log.Get();
  CHECK(entries.size() == FetherController::kMaxLogEntries);
  // 62 entries were ever appended (2 above + 60 filler); only the newest 50
  // survive, oldest first, so seq 13..62 remain and seq 1..12 are gone.
  CHECK(entries.front() == "13\tdebug\tfiller");
  CHECK(entries.back() == "62\tdebug\tfiller");
}

TEST_CASE("Robot state echoes disabled/teleop/auto/estop and publishes once at construction") {
  Fixture f;
  CHECK(f.WaitState("disabled"));

  f.phone.enabled.Set(true);
  f.phone.mode.Set("teleop");
  f.SendAndWait({0, 0, 0, 0}, {});
  CHECK(f.WaitState("teleop"));

  f.phone.mode.Set("auto");
  f.SendAndWait({0, 0, 0, 0}, {});
  CHECK(f.WaitState("auto"));

  f.phone.enabled.Set(false);
  f.SendAndWait({0, 0, 0, 0}, {});
  CHECK(f.WaitState("disabled"));

  f.phone.enabled.Set(true);
  f.phone.estop.Set(true);
  f.SendAndWait({0, 0, 0, 0}, {});
  CHECK(f.WaitState("estop"));

  // The latch keeps the echoed state "estop" even once the phone goes stale.
  f.now += 300'000;
  CHECK_FALSE(f.controller.IsConnected());
  CHECK(f.state.Get() == "estop");
}
