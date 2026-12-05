from commands2.button import Trigger

from .controller import FetherController


class CommandFetherController(FetherController):
    """FetherController plus command-based Triggers, like
    ``CommandXboxController``. Needs the commands2 component. A stale phone
    reads every button False, so bound commands end cleanly."""

    def button(self, button: int) -> Trigger:
        """Trigger for a 1-based button, polled on the scheduler's default loop."""
        return Trigger(lambda: self.get_raw_button(button))

    def connected(self) -> Trigger:
        """True while the phone is connected and fresh."""
        return Trigger(self.is_connected)

    def enabled(self) -> Trigger:
        """True while the phone is connected, fresh, enabled and not e-stopped."""
        return Trigger(self.is_enabled)

    def teleop(self) -> Trigger:
        """True while enabled and the phone requests teleop mode."""
        return Trigger(self.is_teleop)

    def autonomous(self) -> Trigger:
        """True while enabled and the phone requests autonomous mode."""
        return Trigger(self.is_autonomous)

    def estopped(self) -> Trigger:
        """True while the phone's e-stop is latched."""
        return Trigger(self.is_estopped)
