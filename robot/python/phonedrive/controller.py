import math
import threading
from typing import Callable, Optional

import ntcore

AXIS_COUNT = 4
MAX_BUTTONS = 12
DEFAULT_TIMEOUT_MICROS = 250_000

LEFT_X, LEFT_Y, RIGHT_X, RIGHT_Y = range(4)


def _nt_micros() -> int:
    # ntcore's clock counts nanoseconds as of WPILib 2027.
    return ntcore._now() // 1000


class PhoneController:
    """Reads driver input that the PhoneDrive iPhone app publishes over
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
    """

    def __init__(
        self,
        inst: Optional[ntcore.NetworkTableInstance] = None,
        prefix: str = "/PhoneDrive",
        timeout_micros: int = DEFAULT_TIMEOUT_MICROS,
        clock_micros: Optional[Callable[[], int]] = None,
    ) -> None:
        inst = inst or ntcore.NetworkTableInstance.get_default()
        self._timeout = timeout_micros
        self._clock = clock_micros or _nt_micros
        self._lock = threading.Lock()
        self._last_beat_micros = -1
        self._last_seen_beat = 0

        self._axes = inst.get_double_array_topic(f"{prefix}/axes").subscribe([])
        self._buttons = inst.get_boolean_array_topic(f"{prefix}/buttons").subscribe([])
        self._heartbeat = inst.get_integer_topic(f"{prefix}/heartbeat").subscribe(
            0, ntcore.PubSubOptions(periodic=0.01, keep_duplicates=True)
        )
        self._source = inst.get_string_topic(f"{prefix}/source").subscribe("")
        # Stamp each heartbeat with robot-side receive time on the listener thread.
        self._listener = ntcore.NetworkTableListener.create_listener(
            self._heartbeat, ntcore.EventFlags.VALUE_ALL, self._on_heartbeat
        )

    def _on_heartbeat(self, _event: ntcore.Event) -> None:
        now = self._clock()
        with self._lock:
            self._last_seen_beat = self._heartbeat.get()
            self._last_beat_micros = now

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

    def is_connected(self) -> bool:
        """True while heartbeats arrive within the staleness timeout."""
        since = self.get_micros_since_heartbeat()
        return 0 <= since <= self._timeout

    def get_raw_axis(self, axis: int) -> float:
        """Axis value clamped to [-1, 1]; 0 if out of range, missing or stale."""
        if not 0 <= axis < AXIS_COUNT or not self.is_connected():
            return 0.0
        values = self._axes.get()
        if axis >= len(values) or not math.isfinite(values[axis]):
            return 0.0
        return max(-1.0, min(1.0, float(values[axis])))

    def get_raw_button(self, button: int) -> bool:
        """Button state, 1-based; False if out of range, missing or stale."""
        if not 1 <= button <= MAX_BUTTONS or not self.is_connected():
            return False
        values = self._buttons.get()
        return button - 1 < len(values) and bool(values[button - 1])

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
        return self._heartbeat.get()

    def close(self) -> None:
        self._listener.close()
        for sub in (self._axes, self._buttons, self._heartbeat, self._source):
            sub.close()
