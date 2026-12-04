"""Connects to a robot (or robot simulation) as an NT4 client and records the
example project's /PhoneDriveDemo status topics, to check the watchdog end to end.

python3 tools/watch_robot_status.py --host 127.0.0.1 --seconds 10
Prints each change of PhoneConnected with a timestamp and the heartbeat age.
"""
import argparse
import time

import ntcore


def main() -> None:
    ap = argparse.ArgumentParser()
    ap.add_argument("--host", default="127.0.0.1")
    ap.add_argument("--seconds", type=float, default=10)
    args = ap.parse_args()

    inst = ntcore.NetworkTableInstance.create()
    inst.setServer(args.host, ntcore.NetworkTableInstance.kDefaultPort4)
    start_client = getattr(inst, "startClient4", None) or inst.startClient
    start_client("status-watcher")
    connected = inst.getBooleanTopic("/PhoneDriveDemo/PhoneConnected").subscribe(False)
    source = inst.getStringTopic("/PhoneDriveDemo/InputSource").subscribe("")
    age = inst.getDoubleTopic("/PhoneDriveDemo/HeartbeatAgeMs").subscribe(-1)

    start = time.monotonic()
    last = None
    while time.monotonic() - start < args.seconds:
        c = connected.get()
        if c != last:
            print(f"t={time.monotonic() - start:6.2f}s  PhoneConnected={c}  source={source.get()!r}  heartbeatAge={age.get():.0f} ms", flush=True)
            last = c
        time.sleep(0.01)
    inst.stopClient()


if __name__ == "__main__":
    main()
