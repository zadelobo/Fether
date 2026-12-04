from commands2.button import Trigger

from .controller import PhoneController


class CommandPhoneController(PhoneController):
    """PhoneController plus command-based Triggers, like
    ``CommandXboxController``. Needs the commands2 component. A stale phone
    reads every button False, so bound commands end cleanly."""

    def button(self, button: int) -> Trigger:
        """Trigger for a 1-based button, polled on the scheduler's default loop."""
        return Trigger(lambda: self.get_raw_button(button))

    def connected(self) -> Trigger:
        """True while the phone is connected and fresh."""
        return Trigger(self.is_connected)
