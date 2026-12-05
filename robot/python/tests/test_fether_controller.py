import itertools
import time

import ntcore
import pytest

from fether import FetherController


class FakePhone:
    """Stands in for the phone, publishing on a private NT instance."""

    def __init__(self, inst: ntcore.NetworkTableInstance) -> None:
        self.axes = inst.get_double_array_topic("/Fether/axes").publish()
        self.buttons = inst.get_boolean_array_topic("/Fether/buttons").publish()
        self.heartbeat = inst.get_integer_topic("/Fether/heartbeat").publish()
        self.source = inst.get_string_topic("/Fether/source").publish()
        self.mode = inst.get_string_topic("/Fether/mode").publish()
        self.enabled = inst.get_boolean_topic("/Fether/enabled").publish()
        self.estop = inst.get_boolean_topic("/Fether/estop").publish()
        self.robot_state = inst.get_string_topic("/Fether/robot/state").subscribe("")
        self.robot_log = inst.get_string_array_topic("/Fether/robot/log").subscribe([])
        self.beats = itertools.count(1)
        self.beat = 0

    def send(self, axes, buttons, enabled=True, mode="teleop", estop=False) -> None:
        self.axes.set(axes)
        self.buttons.set(buttons)
        self.enabled.set(enabled)
        self.mode.set(mode)
        self.estop.set(estop)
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
    controller = FetherController(inst, "/Fether", 250_000, clock)
    yield inst, phone, clock, controller
    controller.close()
    ntcore.NetworkTableInstance.destroy(inst)


def send_and_wait(phone, clock, controller, axes, buttons, **kwargs):
    clock.now += 1  # any earlier stamp now reads as >= 1 us old
    phone.send(axes, buttons, **kwargs)
    for _ in range(400):
        if controller.get_heartbeat() == phone.beat and controller.get_micros_since_heartbeat() == 0:
            return
        time.sleep(0.005)
    raise AssertionError("heartbeat never landed")


def test_no_phone_reads_disconnected_and_zero(env):
    _, _, _, c = env
    assert not c.is_connected()
    assert not c.is_enabled()
    assert not c.is_estopped()
    assert c.get_mode() == ""
    assert not c.is_teleop()
    assert not c.is_autonomous()
    assert c.get_raw_axis(0) == 0.0
    assert not c.get_raw_button(1)
    assert c.get_micros_since_heartbeat() == -1
    assert c.get_source() == ""


def test_fresh_input_reads_through(env):
    _, phone, clock, c = env
    phone.source.set("touch")
    send_and_wait(phone, clock, c, [0.25, -0.5, 1.0, -1.0], [True, False, True], enabled=True, mode="teleop")
    assert c.is_connected()
    assert c.is_enabled()
    assert c.is_teleop()
    assert not c.is_autonomous()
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
    assert not c.is_enabled()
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
        c = FetherController(inst)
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


def test_missing_enabled_topic_reads_disabled(env):
    """A phone that publishes everything except /enabled is connected but disabled."""
    inst, phone, clock, c = env
    clock.now += 1
    phone.axes.set([0.5, 0, 0, 0])
    phone.buttons.set([True])
    phone.mode.set("teleop")
    phone.estop.set(False)
    phone.beat = next(phone.beats)
    phone.heartbeat.set(phone.beat)  # note: phone.enabled.set(...) deliberately never called
    for _ in range(400):
        if c.get_heartbeat() == phone.beat and c.get_micros_since_heartbeat() == 0:
            break
        time.sleep(0.005)
    else:
        raise AssertionError("heartbeat never landed")
    assert c.is_connected()
    assert not c.is_enabled()
    assert c.get_raw_axis(0) == 0.0
    assert not c.get_raw_button(1)


def test_disabled_phone_reads_zero_but_stays_connected(env):
    _, phone, clock, c = env
    send_and_wait(phone, clock, c, [0.9, 0, 0, 0], [True], enabled=False, mode="teleop")
    assert c.is_connected()
    assert not c.is_enabled()
    assert not c.is_teleop()
    assert c.get_raw_axis(0) == 0.0
    assert not c.get_raw_button(1)
    # get_source/get_button_count only gate on connected, not enabled.
    assert c.get_button_count() == 1


def test_mode_drives_teleop_and_autonomous(env):
    _, phone, clock, c = env
    send_and_wait(phone, clock, c, [0, 0, 0, 0], [], enabled=True, mode="teleop")
    assert c.get_mode() == "teleop"
    assert c.is_teleop() and not c.is_autonomous()

    send_and_wait(phone, clock, c, [0, 0, 0, 0], [], enabled=True, mode="auto")
    assert c.get_mode() == "auto"
    assert c.is_autonomous() and not c.is_teleop()

    send_and_wait(phone, clock, c, [0, 0, 0, 0], [], enabled=True, mode="bogus")
    assert c.get_mode() == ""
    assert not c.is_teleop() and not c.is_autonomous()


def test_estop_latches_and_survives_stale_then_clears_on_fresh_false(env):
    _, phone, clock, c = env
    send_and_wait(phone, clock, c, [0.5, 0, 0, 0], [True], enabled=True, mode="teleop", estop=True)
    assert c.is_estopped()
    assert not c.is_enabled()
    assert c.get_raw_axis(0) == 0.0

    # Going stale (phone still reporting the same estop=True value) keeps the latch.
    clock.now += 251_000
    assert not c.is_connected()
    assert c.is_estopped()

    # A fresh connection that still reports estop=True keeps the latch, and does
    # not re-enable the robot even though enabled=True is still being sent.
    send_and_wait(phone, clock, c, [0.5, 0, 0, 0], [True], enabled=True, mode="teleop", estop=True)
    assert c.is_connected()
    assert c.is_estopped()
    assert not c.is_enabled()

    # Only a connected, fresh estop=False clears it.
    send_and_wait(phone, clock, c, [0.5, 0, 0, 0], [True], enabled=True, mode="teleop", estop=False)
    assert not c.is_estopped()
    assert c.is_enabled()
    assert c.get_raw_axis(0) == 0.5


def test_estop_latch_survives_disconnect(env):
    _, phone, clock, c = env
    send_and_wait(phone, clock, c, [0, 0, 0, 0], [], enabled=True, mode="teleop", estop=True)
    assert c.is_estopped()
    # Stop sending heartbeats entirely (disconnect, not merely stale-but-matching).
    clock.now += 251_000
    assert not c.is_connected()
    assert c.is_estopped()


def test_log_ring_format_cap_and_sequence(env):
    _, _, clock, c = env
    for i in range(60):
        c.log_info(f"msg {i}")
    entries = c._log_entries  # white-box check of the exact ring contents
    assert len(entries) == 50
    seq, level, text = entries[0].split("\t", 2)
    assert text == "msg 10"
    assert level == "info"
    last_seq, _, last_text = entries[-1].split("\t", 2)
    assert last_text == "msg 59"
    assert int(last_seq) == int(seq) + 49
    # Sequence numbers increase monotonically within the buffer.
    seqs = [int(e.split("\t", 1)[0]) for e in entries]
    assert seqs == sorted(seqs)
    assert seqs == list(range(seqs[0], seqs[0] + 50))


def test_log_levels_and_tab_newline_sanitization(env):
    _, _, _, c = env
    c.log_debug("a\tb\nc\rd")
    c.log_warn("warn text")
    c.log_error("error text")
    entries = c._log_entries
    debug_entry = next(e for e in entries if "\tdebug\t" in e)
    _, _, text = debug_entry.split("\t", 2)
    assert text == "a b c d"
    assert any("\twarn\twarn text" in e for e in entries)
    assert any("\terror\terror text" in e for e in entries)


def test_robot_log_published_on_phone_side(env):
    _, phone, _, c = env
    c.log_info("hello")
    for _ in range(100):
        if phone.robot_log.get():
            break
        time.sleep(0.005)
    published = phone.robot_log.get()
    assert published and published[-1].endswith("\tinfo\thello")


def test_state_echo_values(env):
    _, phone, clock, c = env

    def wait_for_state(expected):
        for _ in range(200):
            if phone.robot_state.get() == expected:
                return
            time.sleep(0.005)
        raise AssertionError(f"state never became {expected!r}, was {phone.robot_state.get()!r}")

    wait_for_state("disabled")

    send_and_wait(phone, clock, c, [0, 0, 0, 0], [], enabled=True, mode="teleop")
    wait_for_state("teleop")

    send_and_wait(phone, clock, c, [0, 0, 0, 0], [], enabled=True, mode="auto")
    wait_for_state("auto")

    send_and_wait(phone, clock, c, [0, 0, 0, 0], [], enabled=True, mode="teleop", estop=True)
    wait_for_state("estop")

    # Latch survives disconnect: state stays "estop", not "disabled".
    clock.now += 251_000
    c.is_connected()  # force a poll-time re-evaluation
    wait_for_state("estop")

    send_and_wait(phone, clock, c, [0, 0, 0, 0], [], enabled=True, mode="teleop", estop=False)
    wait_for_state("teleop")
