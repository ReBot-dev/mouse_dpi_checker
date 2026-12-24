# SPDX-FileCopyrightText: 2026 ReBot <rebot_dev@rebotlab.net>
# SPDX-License-Identifier: BSD-3-Clause

import math
import sys

import rclpy
from geometry_msgs.msg import Vector3Stamped
from rcl_interfaces.msg import ParameterDescriptor
from rclpy.executors import ExternalShutdownException
from rclpy.node import Node
from std_msgs.msg import Float64
from std_srvs.srv import Trigger


# an 8000 Hz mouse sends 8000 messages per second: keep a large queue
# so that no movement is lost while the node is busy
QUEUE = 1000


class DpiComparator(Node):
    """Compare the distance two mice report and publish the ratio."""

    def __init__(self):
        super().__init__('dpi_comparator')
        self.reference_dpi = self.number_parameter('reference_dpi', 0.0)
        self.window = self.number_parameter('window', 0.05)
        self.min_distance = self.number_parameter('min_distance', 1000.0)
        self.publish_rate = self.number_parameter('publish_rate', 2.0)
        self.check_parameters()

        self.sum = {'a': [0.0, 0.0], 'b': [0.0, 0.0]}  # counts in this window
        self.distance = {'a': 0.0, 'b': 0.0}           # counts since start
        self.last_received = {'a': None, 'b': None}

        self.create_subscription(
            Vector3Stamped, 'a/mouse_delta', lambda m: self.on_delta('a', m), QUEUE)
        self.create_subscription(
            Vector3Stamped, 'b/mouse_delta', lambda m: self.on_delta('b', m), QUEUE)
        self.ratio_pub = self.create_publisher(Float64, 'dpi_ratio', 10)
        self.dpi_pub = self.create_publisher(Float64, 'estimated_dpi', 10)
        self.create_service(Trigger, 'reset', self.on_reset)
        self.create_timer(self.window, self.close_window)
        self.create_timer(1.0 / self.publish_rate, self.publish_result)

    def number_parameter(self, name, default):
        # accept both 800 and 800.0 on the command line
        value = self.declare_parameter(
            name, default, ParameterDescriptor(dynamic_typing=True)).value
        if isinstance(value, bool) or not isinstance(value, (int, float)):
            raise ValueError(f'{name} must be a number (got {value!r})')
        return float(value)

    def check_parameters(self):
        errors = []
        if not self.window > 0.0:
            errors.append(f'window must be greater than 0 (got {self.window})')
        if not self.publish_rate > 0.0:
            errors.append(f'publish_rate must be greater than 0 (got {self.publish_rate})')
        if not self.min_distance > 0.0:
            errors.append(f'min_distance must be greater than 0 (got {self.min_distance})')
        if not self.reference_dpi >= 0.0:
            errors.append(f'reference_dpi must be 0 or more (got {self.reference_dpi})')
        if errors:
            raise ValueError('; '.join(errors))

    def on_delta(self, mouse, msg):
        x, y = msg.vector.x, msg.vector.y
        if not (math.isfinite(x) and math.isfinite(y)):
            self.get_logger().warn(
                f'ignored a message on {mouse}/mouse_delta with a value that is '
                f'not a finite number (x={x}, y={y})',
                throttle_duration_sec=2.0)
            return
        self.sum[mouse][0] += x
        self.sum[mouse][1] += y
        self.last_received[mouse] = self.get_clock().now()

    def close_window(self):
        for mouse in ('a', 'b'):
            x, y = self.sum[mouse]
            self.distance[mouse] += math.hypot(x, y)
            self.sum[mouse] = [0.0, 0.0]
        self.warn_if_one_side_only()

    def warn_if_one_side_only(self):
        now = self.get_clock().now()
        limit = self.window * 20

        def silent_for(mouse):
            last = self.last_received[mouse]
            if last is None:
                return math.inf
            return (now - last).nanoseconds / 1e9

        for moving, still in (('a', 'b'), ('b', 'a')):
            if silent_for(moving) < self.window * 2 and silent_for(still) > limit:
                self.get_logger().warn(
                    f'only mouse {moving} is moving: no data on {still}/mouse_delta '
                    f'for more than {limit:.2f} s. Check that the two mice are '
                    'fixed together and that mouse_reader for '
                    f'{still} is running on the right device',
                    throttle_duration_sec=2.0)

    def publish_result(self):
        if self.distance['a'] < self.min_distance:
            return
        ratio = self.distance['b'] / self.distance['a']
        self.ratio_pub.publish(Float64(data=ratio))
        if self.reference_dpi > 0.0:
            self.dpi_pub.publish(Float64(data=self.reference_dpi * ratio))

    def on_reset(self, request, response):
        self.sum = {'a': [0.0, 0.0], 'b': [0.0, 0.0]}
        self.distance = {'a': 0.0, 'b': 0.0}
        response.success = True
        response.message = 'cleared the accumulated distance of both mice'
        self.get_logger().info(response.message)
        return response


def main():
    rclpy.init()
    try:
        node = DpiComparator()
    except ValueError as e:
        print(f'dpi_comparator: invalid parameter: {e}', file=sys.stderr)
        rclpy.try_shutdown()
        sys.exit(1)
    try:
        rclpy.spin(node)
    except (KeyboardInterrupt, ExternalShutdownException):
        pass  # stopped with Ctrl+C or by ros2 launch: not an error
    finally:
        node.destroy_node()
        rclpy.try_shutdown()
