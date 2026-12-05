"""Fether example: arcade drive from the phone's left stick (forward) and
right stick (turn). Hold button 1 for half speed. Connection state, motor
outputs and a simulated pose are published under /FetherDemo for Elastic or
AdvantageScope.

The real Driver Station cannot enable this robot in this setup (the Systemcore
DS protocol is not public), so WPILib's own enabled state never flips and
teleop_periodic() never runs. Driving instead happens in robot_periodic(),
gated on phone.is_teleop(); a small demo autonomous command runs while
phone.is_autonomous() is True.
"""

import math

import commands2
import commands2.cmd
import ntcore
import wpilib

from fether import CommandFetherController


class MyRobot(wpilib.TimedRobot):
    def __init__(self) -> None:
        super().__init__()
        self.phone = CommandFetherController()

        self.left_output = 0.0
        self.right_output = 0.0
        self.drive = wpilib.DifferentialDrive(self._set_left, self._set_right)

        # Simulated pose: x, y (m), heading (deg).
        self.x = self.y = self.heading_deg = 0.0

        nt = ntcore.NetworkTableInstance.get_default()
        self.connected_pub = nt.get_boolean_topic("/FetherDemo/PhoneConnected").publish()
        self.enabled_pub = nt.get_boolean_topic("/FetherDemo/PhoneEnabled").publish()
        self.mode_pub = nt.get_string_topic("/FetherDemo/PhoneMode").publish()
        self.source_pub = nt.get_string_topic("/FetherDemo/InputSource").publish()
        self.age_pub = nt.get_double_topic("/FetherDemo/HeartbeatAgeMs").publish()
        self.outputs_pub = nt.get_double_array_topic("/FetherDemo/MotorOutputs").publish()
        self.pose_pub = nt.get_double_array_topic("/FetherDemo/RobotPose").publish()

        self.phone.button(2).on_true(commands2.cmd.run_once(lambda: self.phone.log_info("button 2 pressed")).ignoring_disable(True))
        self.phone.connected().on_false(commands2.cmd.print_("Phone input lost: outputs zeroed").ignoring_disable(True))
        self.phone.estopped().on_true(commands2.cmd.run_once(lambda: self.phone.log_error("e-stop! outputs zeroed")).ignoring_disable(True))

        # Demo autonomous: drive forward at 0.3 for 2 s, then stop, for as long
        # as the phone requests autonomous mode.
        drive_forward_then_stop = commands2.cmd.run_end(
            lambda: self.drive.arcade_drive(0.3, 0.0),
            lambda: self.drive.stop_motor(),
        ).with_timeout(2.0).ignoring_disable(True)  # WPILib stays disabled: the phone enables
        self.phone.autonomous().while_true(drive_forward_then_stop)

    def _set_left(self, value: float) -> None:
        self.left_output = value

    def _set_right(self, value: float) -> None:
        self.right_output = value

    def robot_periodic(self) -> None:
        commands2.CommandScheduler.get_instance().run()

        self.connected_pub.set(self.phone.is_connected())
        self.enabled_pub.set(self.phone.is_enabled())
        self.mode_pub.set(self.phone.get_mode())
        self.source_pub.set(self.phone.get_source())
        age = self.phone.get_micros_since_heartbeat()
        self.age_pub.set(-1.0 if age < 0 else age / 1000.0)

        # WPILib's own enabled state never flips in this setup, so driving
        # happens here instead of teleop_periodic(). The autonomous command
        # above drives independently while phone.is_autonomous() is True; stay
        # out of its way and only arcade-drive from the stick while teleop.
        if self.phone.is_teleop():
            scale = 0.5 if self.phone.get_raw_button(1) else 1.0
            self.drive.arcade_drive(-self.phone.get_left_y() * scale, -self.phone.get_right_x() * scale)
        elif not self.phone.is_autonomous():
            self.drive.stop_motor()

        self.outputs_pub.set([self.left_output, self.right_output])
        self.pose_pub.set([self.x, self.y, self.heading_deg])

    def simulation_periodic(self) -> None:
        # Crude kinematics so the pose moves in sim: 3 m/s top speed, 0.6 m track.
        max_speed, track_width, dt = 3.0, 0.6, 0.02
        vl = self.left_output * max_speed
        vr = self.right_output * max_speed
        v = (vl + vr) / 2
        omega = (vr - vl) / track_width
        heading = math.radians(self.heading_deg)
        self.x += v * math.cos(heading) * dt
        self.y += v * math.sin(heading) * dt
        self.heading_deg = math.remainder(self.heading_deg + math.degrees(omega * dt), 360.0)
