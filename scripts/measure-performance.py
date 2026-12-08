#!/usr/bin/env python3
"""Sample an OpenTile PID (including its embedded engine) without Xcode.

Run the same release build three times, changing --scenario and app state:
  python3 scripts/measure-performance.py --pid PID --scenario paused > paused.csv
  python3 scripts/measure-performance.py --pid PID --scenario idle > idle.csv
  python3 scripts/measure-performance.py --pid PID --scenario gestures > gestures.csv
Pause gestures for paused; enable and leave the trackpad untouched for idle;
repeat move/resize/draw gestures for gestures. Defaults to 60 seconds. Keep the
same apps, power source and display setup between runs. CPU is interval CPU time
as a percentage of one core. RSS is resident memory; physical footprint is
macOS's accounting of memory charged to the process, including compressed memory.
This measures the specified process, not unrelated apps or battery consumption.
"""
import argparse
import csv
import ctypes
import sys
import time


class RusageInfo(ctypes.Structure):
    """macOS <sys/resource.h> rusage_info_v0."""
    _fields_ = [('uuid', ctypes.c_uint8 * 16)] + [
        (name, ctypes.c_uint64) for name in (
            'user_time', 'system_time', 'idle_wakeups', 'interrupt_wakeups', 'pageins',
            'wired_bytes', 'resident_bytes', 'footprint_bytes', 'started', 'exited',
        )
    ]


class MachTimebase(ctypes.Structure):
    _fields_ = [('numer', ctypes.c_uint32), ('denom', ctypes.c_uint32)]


def main():
    parser = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    parser.add_argument('--pid', type=int, required=True)
    parser.add_argument('--scenario', choices=['paused', 'idle', 'gestures'], required=True)
    parser.add_argument('--duration', type=float, default=60)
    parser.add_argument('--interval', type=float, default=1)
    args = parser.parse_args()
    if not (0 < args.pid < 2**31) or not (0 < args.interval <= args.duration < float('inf')):
        parser.error('Use a positive 32-bit PID and 0 < interval <= duration < infinity')
    if sys.platform != 'darwin':
        parser.error('Sampling requires macOS')
    lib = ctypes.CDLL('/usr/lib/libSystem.B.dylib')
    lib.proc_pid_rusage.argtypes = [ctypes.c_int, ctypes.c_int, ctypes.POINTER(RusageInfo)]
    lib.mach_timebase_info.argtypes = [ctypes.POINTER(MachTimebase)]
    timebase = MachTimebase()
    if lib.mach_timebase_info(ctypes.byref(timebase)) != 0:
        raise RuntimeError('Cannot read Mach timebase')
    seconds_per_tick = timebase.numer / timebase.denom / 1e9
    usage = RusageInfo()

    def sample():
        if lib.proc_pid_rusage(args.pid, 0, ctypes.byref(usage)) != 0 or usage.exited:
            raise RuntimeError('Target process exited or cannot be sampled')
        return time.monotonic(), usage.user_time + usage.system_time

    previous_time, previous_cpu = sample()
    identity = usage.started
    start = previous_time
    writer = csv.writer(sys.stdout)
    writer.writerow(['scenario', 'elapsed_seconds', 'cpu_percent_one_core', 'rss_mib', 'physical_footprint_mib'])
    while previous_time - start < args.duration:
        time.sleep(min(args.interval, args.duration - (previous_time - start)))
        current_time, current_cpu = sample()
        if usage.started != identity or current_cpu < previous_cpu:
            raise RuntimeError('Target process changed during sampling')
        cpu = (current_cpu - previous_cpu) * seconds_per_tick / (current_time - previous_time) * 100
        writer.writerow([args.scenario, f'{current_time - start:.3f}', f'{cpu:.3f}',
                         f'{usage.resident_bytes / 2**20:.3f}', f'{usage.footprint_bytes / 2**20:.3f}'])
        sys.stdout.flush()
        previous_time, previous_cpu = current_time, current_cpu


if __name__ == '__main__':
    try:
        main()
    except (RuntimeError, OSError) as error:
        sys.exit(str(error))
