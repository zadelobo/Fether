import itertools
import math
import threading
from typing import Callable, Optional

import ntcore

AXIS_COUNT = 4
MAX_BUTTONS = 12
DEFAULT_TIMEOUT_MICROS = 250_000
MAX_LOG_ENTRIES = 50
_VALID_MODES = ("teleop", "auto")
# robot/battery is republished at most this often.
BATTERY_PERIOD_MICROS = 500_000
# Readings below this are treated as "no battery sensor" and not published.
MIN_REAL_BATTERY_VOLTS = 1.0

LEFT_X, LEFT_Y, RIGHT_X, RIGHT_Y = range(4)

# Log sequence numbers are monotonically increasing per process, shared by
# every FetherController instance (there is normally only one).
_log_seq = itertools.count(1)


def _nt_micros() -> int:
    # ntcore's clock counts nanoseconds as of WPILib 2027.
    return ntcore._now() // 1000


def _robot_battery_voltage() -> float:
    # Imported lazily so the module loads without wpilib (tests use ntcore only).
    import wpilib

    return wpilib.RobotController.get_battery_voltage()


class FetherController:
    """Reads driver input that the Fether iPhone app publishes over
    NetworkTables, with the same surface as ``wpilib.GenericHID`` so it can
    replace a gamepad with a one-line change.

    Safety: if the phone's heartbeat has not changed for the staleness timeout
    (250 ms by default), ``is_connected()`` returns False and every axis and
    button reads zero/False. Staleness is measured by robot-side receive time,
    so it does not depend on how often robot code calls this class or on the
    phone's clock.

    Axes: 0 left_x, 1 left_y, 2 right_x, 3 right_y, each -1 to 1. Y is negative
    when the stick is pushed forward, matching ``XboxController.get_left_y()``.
    Buttons are numbered from 1 like ``GenericHID.get_raw_button()``.

    Enable/mode: the real Driver Station cannot be used against a Systemcore
    in this setup (its DS protocol is not public), so the phone itself drives
    enable and mode over the same NetworkTables prefix. The robot is enabled
    only while the phone is connected, fresh, and its ``enabled`` topic is
    true; ``get_raw_axis``/``get_raw_button`` (and the ``get_left_x`` family)
    read zero/False unless enabled. The robot's view of all of this, plus a
    small log, is published back to the phone under ``<prefix>/robot``.
    """

    def __init__(
        self,
        inst: Optional[ntcore.NetworkTableInstance] = None,
        prefix: str = "/Fether",
        timeout_micros: int = DEFAULT_TIMEOUT_MICROS,
        clock_micros: Optional[Callable[[], int]] = None,
    ) -> None:
        inst = inst or ntcore.NetworkTableInstance.get_default()
        self._timeout = timeout_micros
        self._clock = clock_micros or _nt_micros
        # Reentrant: _evaluate_state() is called both directly and from
        # methods (is_connected(), logging helpers) that also take the lock.
        self._lock = threading.RLock()
        self._last_beat_micros = -1
        self._last_seen_beat = 0

        self._axes = inst.get_double_array_topic(f"{prefix}/axes").subscribe([])
        self._buttons = inst.get_boolean_array_topic(f"{prefix}/buttons").subscribe([])
        self._pov = inst.get_integer_topic(f"{prefix}/pov").subscribe(-1)
        self._heartbeat = inst.get_integer_topic(f"{prefix}/heartbeat").subscribe(
            0, ntcore.PubSubOptions(periodic=0.01, keep_duplicates=True)
        )
        self._source = inst.get_string_topic(f"{prefix}/source").subscribe("")
        self._mode = inst.get_string_topic(f"{prefix}/mode").subscribe("")
        self._enabled_topic = inst.get_boolean_topic(f"{prefix}/enabled").subscribe(False)

        self._state_pub = inst.get_string_topic(f"{prefix}/robot/state").publish()
        self._log_pub = inst.get_string_array_topic(f"{prefix}/robot/log").publish()
        self._log_entries: list[str] = []
        self._battery_pub = inst.get_double_topic(f"{prefix}/robot/battery").publish()
        self._voltage: Optional[Callable[[], float]] = _robot_battery_voltage
        self._last_battery_micros = -1

        # Cached state, protected by _lock and refreshed by _evaluate_state()
        # (see its docstring for when that happens).
        self._cached_connected = False
        self._cached_enabled = False
        self._cached_mode = ""
        self._last_connected = False
        self._last_enabled = False
        self._last_mode = ""
        self._last_state: Optional[str] = None

        # Stamp each heartbeat with robot-side receive time on the listener thread.
        self._listener = ntcore.NetworkTableListener.create_listener(
            self._heartbeat, ntcore.EventFlags.VALUE_ALL, self._on_heartbeat
        )

        self._evaluate_state()  # publishes the initial "disabled" state.

    def _on_heartbeat(self, _event: ntcore.Event) -> None:
        now = self._clock()
        with self._lock:
            self._last_seen_beat = self._heartbeat.get()
            self._last_beat_micros = now
        self._evaluate_state()

    def get_micros_since_heartbeat(self) -> int:
        """Microseconds since the last heartbeat, or -1 if none has arrived."""
        beat = self._heartbeat.get()
        now = self._clock()
        with self._lock:
            # Backstop for a missed listener event: an unseen heartbeat value is fresh now.
            if beat != self._last_seen_beat:
                self._last_seen_beat = beat
                self._last_beat_micros = now
            last = self._last_beat_micros
        return -1 if last < 0 else now - last

    def _raw_connected(self) -> bool:
        since = self.get_micros_since_heartbeat()
        return 0 <= since <= self._timeout

    def _log_locked(self, level: str, text: str) -> None:
        """Appends a log entry and republishes the ring buffer. Caller holds _lock."""
        text = text.replace("\t", " ").replace("\n", " ").replace("\r", " ")
        seq = next(_log_seq)
        self._log_entries.append(f"{seq}\t{level}\t{text}")
        if len(self._log_entries) > MAX_LOG_ENTRIES:
            del self._log_entries[: len(self._log_entries) - MAX_LOG_ENTRIES]
        self._log_pub.set(list(self._log_entries))

    def _log(self, level: str, text: str) -> None:
        with self._lock:
            self._log_locked(level, text)

    def log_debug(self, text: str) -> None:
        self._log("debug", text)

    def log_info(self, text: str) -> None:
        self._log("info", text)

    def log_warn(self, text: str) -> None:
        self._log("warn", text)

    def log_error(self, text: str) -> None:
        self._log("error", text)

    def _evaluate_state(self) -> None:
        """Idempotent, lock-guarded: observes the phone's current fresh state,
        logs each transition once, and republishes ``<prefix>/robot/state``
        on change. Called from the heartbeat listener and from every public
        getter below, following the same poll-time backstop pattern as the
        heartbeat staleness check, so a transition to stale/disconnected is
        caught even if robot code only ever polls."""
        connected = self._raw_connected()
        with self._lock:
            if connected:
                enabled = bool(self._enabled_topic.get())
                raw_mode = self._mode.get()
                mode = raw_mode if raw_mode in _VALID_MODES else ""
            else:
                mode = ""
                enabled = False

            if connected != self._last_connected:
                self._log_locked("info" if connected else "warn", "phone connected" if connected else "phone lost")
                self._last_connected = connected

            if enabled != self._last_enabled:
                self._log_locked("info", "enabled" if enabled else "disabled")
                self._last_enabled = enabled

            if mode != self._last_mode:
                self._log_locked("info", f"mode changed to {mode or 'none'}")
                self._last_mode = mode

            self._cached_connected = connected
            self._cached_enabled = enabled
            self._cached_mode = mode

            if enabled and mode == "teleop":
                state = "teleop"
            elif enabled and mode == "auto":
                state = "auto"
            else:
                state = "disabled"

            if state != self._last_state:
                self._last_state = state
                self._state_pub.set(state)

            # Battery, for the phone's status corner: only while a phone
            # listens, at most twice a second.
            if connected and self._voltage is not None:
                now = self._clock()
                if self._last_battery_micros < 0 or now - self._last_battery_micros >= BATTERY_PERIOD_MICROS:
                    self._last_battery_micros = now
                    try:
                        volts = self._voltage()
                        # Under 1 V means no sense hardware (the Pi 5 Systemcore
                        # image reads 0): leave the topic unset so the app shows
                        # "--" rather than a red 0.0 V.
                        if volts >= MIN_REAL_BATTERY_VOLTS:
                            self._battery_pub.set(round(volts * 100.0) / 100.0)
                    except Exception as e:
                        # A bad voltage source must never take down driver input:
                        # every getter runs through here. Stop publishing instead.
                        self._voltage = None
                        self._log_locked("warn", f"battery voltage unavailable, not publishing it: {e!r}")

    def set_battery_voltage_supplier(self, supplier: Optional[Callable[[], float]]) -> None:
        """Replaces the reading published on ``<prefix>/robot/battery`` (for
        tests, or a robot that measures voltage elsewhere). Defaults to
        ``wpilib.RobotController.get_battery_voltage()``; None stops publishing."""
        with self._lock:
            self._voltage = supplier
            self._last_battery_micros = -1

    def is_connected(self) -> bool:
        """True while heartbeats arrive within the staleness timeout."""
        self._evaluate_state()
        with self._lock:
            return self._cached_connected

    def is_enabled(self) -> bool:
        """True while the phone is connected, fresh, and reports enabled."""
        self._evaluate_state()
        with self._lock:
            return self._cached_enabled

    def get_mode(self) -> str:
        """"teleop" or "auto" as currently requested by a connected phone; "" otherwise."""
        self._evaluate_state()
        with self._lock:
            return self._cached_mode

    def is_teleop(self) -> bool:
        """True while enabled and the phone requests teleop mode."""
        self._evaluate_state()
        with self._lock:
            return self._cached_enabled and self._cached_mode == "teleop"

    def is_autonomous(self) -> bool:
        """True while enabled and the phone requests autonomous mode."""
        self._evaluate_state()
        with self._lock:
            return self._cached_enabled and self._cached_mode == "auto"

    def get_raw_axis(self, axis: int) -> float:
        """Axis value clamped to [-1, 1]; 0 if out of range, missing, stale or not enabled."""
        if not 0 <= axis < AXIS_COUNT or not self.is_enabled():
            return 0.0
        values = self._axes.get()
        if axis >= len(values) or not math.isfinite(values[axis]):
            return 0.0
        return max(-1.0, min(1.0, float(values[axis])))

    def get_raw_button(self, button: int) -> bool:
        """Button state, 1-based; False if out of range, missing, stale or not enabled."""
        if not 1 <= button <= MAX_BUTTONS or not self.is_enabled():
            return False
        values = self._buttons.get()
        return button - 1 < len(values) and bool(values[button - 1])

    def get_pov(self) -> int:
        """D-pad as a WPILib POV angle: 0 up, 90 right, 180 down, 270 left, diagonals
        in between. -1 when released, missing, stale or not enabled."""
        if not self.is_enabled():
            return -1
        v = int(self._pov.get())
        return v if 0 <= v <= 315 and v % 45 == 0 else -1

    def get_left_x(self) -> float:
        return self.get_raw_axis(LEFT_X)

    def get_left_y(self) -> float:
        return self.get_raw_axis(LEFT_Y)

    def get_right_x(self) -> float:
        return self.get_raw_axis(RIGHT_X)

    def get_right_y(self) -> float:
        return self.get_raw_axis(RIGHT_Y)

    def get_button_count(self) -> int:
        """Buttons in the phone's current layout (12 for a game controller); 0 if not connected."""
        return min(len(self._buttons.get()), MAX_BUTTONS) if self.is_connected() else 0

    def get_source(self) -> str:
        """"touch" or "gamepad"; empty if not connected."""
        return self._source.get() if self.is_connected() else ""

    def get_heartbeat(self) -> int:
        """Last heartbeat value received (0 before the first)."""
        self._evaluate_state()
        return self._heartbeat.get()

    def close(self) -> None:
        self._listener.close()
        for sub in (
            self._axes,
            self._buttons,
            self._pov,
            self._heartbeat,
            self._source,
            self._mode,
            self._enabled_topic,
        ):
            sub.close()
        self._state_pub.close()
        self._log_pub.close()
        self._battery_pub.close()
