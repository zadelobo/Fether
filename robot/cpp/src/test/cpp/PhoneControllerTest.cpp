#include <atomic>
#include <chrono>
#include <thread>
#include <vector>

#include <catch2/catch_test_macros.hpp>

#include "phonedrive/PhoneController.hpp"
#include "wpi/nt/BooleanArrayTopic.hpp"
#include "wpi/nt/DoubleArrayTopic.hpp"
#include "wpi/nt/IntegerTopic.hpp"
#include "wpi/nt/NetworkTableInstance.hpp"
#include "wpi/nt/StringTopic.hpp"

using phonedrive::PhoneController;

namespace {

// Stands in for the phone, publishing on a private NT instance.
struct FakePhone {
  explicit FakePhone(wpi::nt::NetworkTableInstance inst)
      : axes{inst.GetDoubleArrayTopic("/PhoneDrive/axes").Publish()},
        buttons{inst.GetBooleanArrayTopic("/PhoneDrive/buttons").Publish()},
        heartbeat{inst.GetIntegerTopic("/PhoneDrive/heartbeat").Publish()},
        source{inst.GetStringTopic("/PhoneDrive/source").Publish()} {}

  void Send(std::vector<double> a, std::vector<int> b) {
    axes.Set(a);
    buttons.Set(b);
    heartbeat.Set(++beat);
  }

  wpi::nt::DoubleArrayPublisher axes;
  wpi::nt::BooleanArrayPublisher buttons;
  wpi::nt::IntegerPublisher heartbeat;
  wpi::nt::StringPublisher source;
  int64_t beat = 0;
};

struct Fixture {
  Fixture()
      : inst{wpi::nt::NetworkTableInstance::Create()},
        phone{inst},
        controller{inst, "/PhoneDrive", PhoneController::kDefaultTimeoutMicros,
                   [this] { return now.load(); }} {}
  ~Fixture() { wpi::nt::NetworkTableInstance::Destroy(inst); }

  // The clock is frozen while waiting, so a stamp from this send reads as 0 µs old.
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
  }

  std::atomic<int64_t> now{1'000'000};
  wpi::nt::NetworkTableInstance inst;
  FakePhone phone;
  PhoneController controller;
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

TEST_CASE("Fresh input reads through with GenericHID conventions") {
  Fixture f;
  f.phone.source.Set("touch");
  f.SendAndWait({0.25, -0.5, 1.0, -1.0}, {1, 0, 1});
  CHECK(f.controller.IsConnected());
  CHECK(f.controller.GetLeftX() == 0.25);
  CHECK(f.controller.GetLeftY() == -0.5);
  CHECK(f.controller.GetRightX() == 1.0);
  CHECK(f.controller.GetRightY() == -1.0);
  CHECK(f.controller.GetRawButton(1));
  CHECK_FALSE(f.controller.GetRawButton(2));
  CHECK(f.controller.GetRawButton(3));
  CHECK(f.controller.GetButtonCount() == 3);
  CHECK(f.controller.GetSource() == "touch");
}

TEST_CASE("Out-of-range indexes and short arrays read zero, never throw") {
  Fixture f;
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
  f.SendAndWait({3.0, -7.0, 0.0, 0.0}, {});
  CHECK(f.controller.GetRawAxis(0) == 1.0);
  CHECK(f.controller.GetRawAxis(1) == -1.0);
}

TEST_CASE("Watchdog zeros everything 250 ms after the last heartbeat") {
  Fixture f;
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
    PhoneController controller{inst};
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
