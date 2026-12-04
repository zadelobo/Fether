import itertools
import time

import ntcore
import pytest

from phonedrive import PhoneController


class FakePhone:
    """Stands in for the phone, publishing on a private NT instance."""

    def __init__(self, inst: ntcore.NetworkTableInstance) -> None:
        self.axes = inst.get_double_array_topic("/PhoneDrive/axes").publish()
        self.buttons = inst.get_boolean_array_topic("/PhoneDrive/buttons").publish()
        self.heartbeat = inst.get_integer_topic("/PhoneDrive/heartbeat").publish()
        self.source = inst.get_string_topic("/PhoneDrive/source").publish()
        self.beats = itertools.count(1)
        self.beat = 0

    def send(self, axes, buttons) -> None:
        self.axes.set(axes)
        self.buttons.set(buttons)
        self.beat = next(self.beats)
        self.heartbeat.set(self.beat)


class Clock:
    def __init__(self) -> None:
        self.now = 1_000_000

    def __call__(self) -> int:
        return self.now


@pytest.fixture
def env():
    inst = ntcore.NetworkTableInstance.create()
    phone = FakePhone(inst)
    clock = Clock()
    controller = PhoneController(inst, "/PhoneDrive", 250_000, clock)
    yield inst, phone, clock, controller
    controller.close()
    ntcore.NetworkTableInstance.destroy(inst)


def send_and_wait(phone, clock, controller, axes, buttons):
    clock.now += 1  # any earlier stamp now reads as >= 1 us old
    phone.send(axes, buttons)
    for _ in range(400):
        if controller.get_heartbeat() == phone.beat and controller.get_micros_since_heartbeat() == 0:
            return
        time.sleep(0.005)
    raise AssertionError("heartbeat never landed")


def test_no_phone_reads_disconnected_and_zero(env):
    _, _, _, c = env
    assert not c.is_connected()
    assert c.get_raw_axis(0) == 0.0
    assert not c.get_raw_button(1)
    assert c.get_micros_since_heartbeat() == -1
    assert c.get_source() == ""


def test_fresh_input_reads_through(env):
    _, phone, clock, c = env
    phone.source.set("touch")
    send_and_wait(phone, clock, c, [0.25, -0.5, 1.0, -1.0], [True, False, True])
    assert c.is_connected()
    assert (c.get_left_x(), c.get_left_y(), c.get_right_x(), c.get_right_y()) == (0.25, -0.5, 1.0, -1.0)
    assert c.get_raw_button(1) and not c.get_raw_button(2) and c.get_raw_button(3)
    assert c.get_button_count() == 3
    assert c.get_source() == "touch"


def test_out_of_range_and_short_arrays_read_zero(env):
    _, phone, clock, c = env
    send_and_wait(phone, clock, c, [0.5], [True])
    assert c.get_raw_axis(0) == 0.5
    assert c.get_raw_axis(1) == 0.0
    assert c.get_raw_axis(-1) == 0.0
    assert c.get_raw_axis(4) == 0.0
    assert not c.get_raw_button(0)
    assert not c.get_raw_button(2)
    assert not c.get_raw_button(13)


def test_axes_clamp(env):
    _, phone, clock, c = env
    send_and_wait(phone, clock, c, [3.0, -7.0, float("nan"), 0.0], [])
    assert c.get_raw_axis(0) == 1.0
    assert c.get_raw_axis(1) == -1.0
    assert c.get_raw_axis(2) == 0.0


def test_watchdog_zeros_everything_after_250ms(env):
    _, phone, clock, c = env
    send_and_wait(phone, clock, c, [0.8] * 4, [True, True])
    clock.now += 250_000
    assert c.is_connected()
    assert c.get_left_x() == 0.8

    clock.now += 1
    assert not c.is_connected()
    assert [c.get_raw_axis(i) for i in range(4)] == [0.0] * 4
    assert not c.get_raw_button(1)
    assert c.get_button_count() == 0

    send_and_wait(phone, clock, c, [0.1, 0, 0, 0], [False, False])
    assert c.is_connected()
    assert c.get_left_x() == 0.1


def test_real_clock_connects_then_goes_stale():
    # Guards the clock units (ntcore's clock is nanoseconds in 2027).
    inst = ntcore.NetworkTableInstance.create()
    try:
        phone = FakePhone(inst)
        c = PhoneController(inst)
        phone.send([0.5, 0, 0, 0], [True])
        deadline = time.monotonic() + 0.5
        while not c.is_connected() and time.monotonic() < deadline:
            time.sleep(0.005)
        assert c.is_connected()
        assert c.get_left_x() == 0.5
        time.sleep(0.3)
        assert not c.is_connected()
        assert c.get_left_x() == 0.0
        c.close()
    finally:
        ntcore.NetworkTableInstance.destroy(inst)
