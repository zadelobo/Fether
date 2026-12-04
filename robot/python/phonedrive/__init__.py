"""PhoneDrive robot-side reader for RobotPy 2027. Copy this folder into your project."""

from .controller import DEFAULT_TIMEOUT_MICROS, PhoneController

__all__ = ["PhoneController", "DEFAULT_TIMEOUT_MICROS"]

try:  # CommandPhoneController needs the commands2 component.
    from .command_controller import CommandPhoneController

    __all__.append("CommandPhoneController")
except ImportError:  # pragma: no cover
    pass
