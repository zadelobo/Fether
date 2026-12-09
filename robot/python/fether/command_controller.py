from commands2.button import Trigger

from .controller import FetherController


class CommandFetherController(FetherController):
    """FetherController plus command-based Triggers, like
    ``CommandXboxController``. Needs the commands2 component. A stale phone
    reads every button False, so bound commands end cleanly."""

    def button(self, button: int) -> Trigger:
        """Trigger for a 1-based button, polled on the scheduler's default loop."""
        return Trigger(lambda: self.get_raw_button(button))

    def pov(self, angle: int) -> Trigger:
        """Trigger for a D-pad angle (0, 45, ... 315); diagonals do not trigger the cardinals."""
        return Trigger(lambda: self.get_pov() == angle)

    def pov_up(self) -> Trigger:
        return self.pov(0)

    def pov_right(self) -> Trigger:
        return self.pov(90)

    def pov_down(self) -> Trigger:
        return self.pov(180)

    def pov_left(self) -> Trigger:
        return self.pov(270)

    def connected(self) -> Trigger:
        """True while the phone is connected and fresh."""
        return Trigger(self.is_connected)

    def enabled(self) -> Trigger:
        """True while the phone is connected, fresh and enabled."""
        return Trigger(self.is_enabled)

    def teleop(self) -> Trigger:
        """True while enabled and the phone requests teleop mode."""
        return Trigger(self.is_teleop)

    def autonomous(self) -> Trigger:
        """True while enabled and the phone requests autonomous mode."""
        return Trigger(self.is_autonomous)
