# SPDX-FileCopyrightText: 2026 ReBot <rebot_dev@rebotlab.net>
# SPDX-License-Identifier: BSD-3-Clause

import glob
import os
import struct
import sys
import threading
import time

import rclpy
from geometry_msgs.msg import Vector3Stamped
from rclpy.executors import ExternalShutdownException
from rclpy.node import Node

# struct input_event in <linux/input.h>: time (sec, usec), type, code, value
EVENT_FORMAT = 'llHHi'
EVENT_SIZE = struct.calcsize(EVENT_FORMAT)
EV_SYN, EV_REL = 0x00, 0x02
SYN_REPORT, SYN_DROPPED = 0, 3
REL_X, REL_Y = 0x00, 0x01


class DeviceError(Exception):
    pass


def read_text(path):
    try:
        with open(path) as f:
            return f.read().strip()
    except OSError:
        return ''


def has_rel_xy(event_dir):
    """Return True if the device reports REL_X and REL_Y (moves like a mouse)."""
    words = read_text(os.path.join(event_dir, 'device/capabilities/rel')).split()
    if not words:
        return False
    return int(words[-1], 16) & 0b11 == 0b11


def list_mice():
    mice = []
    for event_dir in sorted(glob.glob('/sys/class/input/event*')):
        if has_rel_xy(event_dir):
            name = read_text(os.path.join(event_dir, 'device/name'))
            mice.append(('/dev/input/' + os.path.basename(event_dir), name))
    return mice


def find_device(name):
    mice = list_mice()
    found = [(path, n) for path, n in mice if name.lower() in n.lower()]
    if len(found) == 1:
        return found[0][0]
    available = '\n'.join(f'  {path}: {n}' for path, n in mice) or '  (none)'
    if not found:
        raise DeviceError(
            f'no mouse whose name contains "{name}". Mice found:\n{available}')
    raise DeviceError(
        f'{len(found)} mice match "{name}". Use a longer device_name, or '
        f'device_path to choose one:\n'
        + '\n'.join(f'  {path}: {n}' for path, n in found))


class MouseReader(Node):
    """Read movement from an evdev device file and publish it."""

    def __init__(self):
        super().__init__('mouse_reader')
        name = self.declare_parameter('device_name', '').value
        path = self.declare_parameter('device_path', '').value
        if path:
            if not os.path.exists(path):
                raise DeviceError(f'device_path "{path}" does not exist')
            self.path = path
        elif name:
            self.path = find_device(name)
        else:
            raise DeviceError(
                'set device_name (part of the mouse name) or device_path '
                '(such as /dev/input/event5)')

        self.pub = self.create_publisher(Vector3Stamped, 'mouse_delta', 1000)
        self.exit_code = 0
        self.get_logger().info(f'reading {self.path}')
        threading.Thread(target=self.read_loop, daemon=True).start()

    def read_loop(self):
        try:
            with open(self.path, 'rb') as f:
                self.read_events(f)
            self.get_logger().warn(f'{self.path} ended (no more data)')
        except PermissionError:
            self.get_logger().error(
                f'permission denied: cannot read {self.path}. Add your user to the '
                'input group (sudo usermod -aG input $USER) and log in again')
            self.exit_code = 1
        except OSError as e:
            self.get_logger().error(
                f'cannot read {self.path}: {e.strerror}. The mouse may have been '
                'unplugged')
            self.exit_code = 1
        time.sleep(0.5)  # let the last messages go out
        rclpy.try_shutdown()

    def read_events(self, f):
        dx = dy = 0
        dropped = False
        while True:
            data = f.read(EVENT_SIZE)
            if len(data) < EVENT_SIZE:
                return
            sec, usec, ev_type, code, value = struct.unpack(EVENT_FORMAT, data)
            if ev_type == EV_REL and code == REL_X:
                dx += value
            elif ev_type == EV_REL and code == REL_Y:
                dy += value
            elif ev_type == EV_SYN and code == SYN_DROPPED:
                # the kernel buffer overflowed: this report is incomplete
                dropped = True
                self.get_logger().warn(
                    'some reports were lost (SYN_DROPPED)', throttle_duration_sec=2.0)
            elif ev_type == EV_SYN and code == SYN_REPORT:
                if not dropped and (dx or dy):
                    self.publish(sec, usec, dx, dy)
                dx = dy = 0
                dropped = False

    def publish(self, sec, usec, dx, dy):
        msg = Vector3Stamped()
        msg.header.stamp.sec = sec
        msg.header.stamp.nanosec = usec * 1000
        msg.header.frame_id = self.path
        msg.vector.x = float(dx)
        msg.vector.y = float(dy)
        self.pub.publish(msg)


def main():
    rclpy.init()
    try:
        node = MouseReader()
    except DeviceError as e:
        print(f'mouse_reader: {e}', file=sys.stderr)
        rclpy.try_shutdown()
        sys.exit(1)
    try:
        rclpy.spin(node)
    except (KeyboardInterrupt, ExternalShutdownException):
        pass  # stopped with Ctrl+C, by ros2 launch, or at the end of the device file
    finally:
        node.destroy_node()
        rclpy.try_shutdown()
    sys.exit(node.exit_code)
