"""Fether robot-side reader for RobotPy 2027. Copy this folder into your project."""

from .controller import DEFAULT_TIMEOUT_MICROS, FetherController

__all__ = ["FetherController", "DEFAULT_TIMEOUT_MICROS"]

try:  # CommandFetherController needs the commands2 component.
    from .command_controller import CommandFetherController

    __all__.append("CommandFetherController")
except ImportError:  # pragma: no cover
    pass
