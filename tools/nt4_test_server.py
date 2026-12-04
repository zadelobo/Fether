"""Runs a real ntcore NT4 server and checks what a PhoneDrive client publishes.

pip install pyntcore
python3 tools/nt4_test_server.py --seconds 8      # then start the app or phonedrive-cli

Prints every value received, then a summary: topics seen, update rate,
heartbeat monotonicity, largest heartbeat gap, and the final axes value.
Exit code is 0 only if all checks pass.
"""
import argparse
import sys
import time

import ntcore


def main() -> int:
    ap = argparse.ArgumentParser()
    ap.add_argument("--seconds", type=float, default=8)
    ap.add_argument("--port", type=int, default=5810)
    ap.add_argument("--expect-final-zero", action="store_true",
                    help="require the last axes value to be all zeros (clean suspend)")
    ap.add_argument("--quiet", action="store_true")
    args = ap.parse_args()

    inst = ntcore.NetworkTableInstance.create()
    inst.startServer(listen_address="127.0.0.1", port3=0, port4=args.port)
    opts = ntcore.PubSubOptions(sendAll=True, keepDuplicates=True, pollStorage=100)
    axes = inst.getDoubleArrayTopic("/PhoneDrive/axes").subscribe([], opts)
    buttons = inst.getBooleanArrayTopic("/PhoneDrive/buttons").subscribe([], opts)
    hb = inst.getIntegerTopic("/PhoneDrive/heartbeat").subscribe(0, opts)
    source = inst.getStringTopic("/PhoneDrive/source").subscribe("", opts)

    beats, beat_times, axes_vals, button_vals, sources = [], [], [], [], []
    clients_seen = set()
    end = time.monotonic() + args.seconds
    while time.monotonic() < end:
        now = time.monotonic()
        for v in hb.readQueue():
            beats.append(v.value)
            beat_times.append(now)
        axes_vals += [list(v.value) for v in axes.readQueue()]
        button_vals += [list(v.value) for v in buttons.readQueue()]
        sources += [v.value for v in source.readQueue()]
        for c in inst.getConnections():
            clients_seen.add(c.remote_id)
        time.sleep(0.005)

    if not args.quiet:
        for a in axes_vals[:: max(1, len(axes_vals) // 15)]:
            print("axes", [round(x, 3) for x in a])
    duration = (beat_times[-1] - beat_times[0]) if len(beat_times) > 1 else 0
    rate = (len(beats) - 1) / duration if duration else 0
    gaps = [b - a for a, b in zip(beat_times, beat_times[1:])]
    monotonic = all(b > a for a, b in zip(beats, beats[1:]))
    print(f"clients: {sorted(clients_seen)}")
    print(f"heartbeats: {len(beats)}  rate: {rate:.1f} Hz  max gap: {max(gaps, default=0)*1000:.0f} ms  monotonic: {monotonic}")
    print(f"sources: {sources}  buttons samples: {button_vals[-1:] if button_vals else None}")
    print(f"final axes: {axes_vals[-1] if axes_vals else None}")

    checks = {
        "client name prefix": any(c.startswith("PhoneDrive-") for c in clients_seen),
        "received heartbeats": len(beats) > 10,
        "rate 40-60 Hz": 40 <= rate <= 60,
        "heartbeat monotonic": monotonic,
        "source announced": bool(sources),
        "axes length 4": bool(axes_vals) and all(len(a) == 4 for a in axes_vals),
        "axes in range": all(-1 <= x <= 1 for a in axes_vals for x in a),
    }
    if args.expect_final_zero:
        checks["final axes zero"] = bool(axes_vals) and axes_vals[-1] == [0, 0, 0, 0]
    for k, ok in checks.items():
        print(f"  {'PASS' if ok else 'FAIL'}  {k}")
    inst.stopServer()
    return 0 if all(checks.values()) else 1


if __name__ == "__main__":
    sys.exit(main())
