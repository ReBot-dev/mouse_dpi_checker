# SPDX-FileCopyrightText: 2026 ReBot <rebot_dev@rebotlab.net>
# SPDX-License-Identifier: BSD-3-Clause

from launch import LaunchDescription
from launch.actions import DeclareLaunchArgument, Shutdown
from launch.substitutions import LaunchConfiguration
from launch_ros.actions import Node
from launch_ros.parameter_descriptions import ParameterValue


def reader(mouse):
    # if a reader stops (wrong device, unplugged), stop everything
    return Node(
        package='mouse_dpi_checker',
        executable='mouse_reader',
        namespace=mouse,
        parameters=[{
            'device_name': ParameterValue(
                LaunchConfiguration(f'name_{mouse}'), value_type=str),
            'device_path': ParameterValue(
                LaunchConfiguration(f'path_{mouse}'), value_type=str),
        }],
        output='screen',
        on_exit=Shutdown(),
    )


def generate_launch_description():
    args = [
        DeclareLaunchArgument('name_a', default_value='',
                              description='part of the name of mouse A (the reference)'),
        DeclareLaunchArgument('path_a', default_value='',
                              description='device file of mouse A (overrides name_a)'),
        DeclareLaunchArgument('name_b', default_value='',
                              description='part of the name of mouse B'),
        DeclareLaunchArgument('path_b', default_value='',
                              description='device file of mouse B (overrides name_b)'),
        DeclareLaunchArgument('reference_dpi', default_value='0',
                              description='DPI of mouse A (0: do not estimate DPI)'),
    ]
    comparator = Node(
        package='mouse_dpi_checker',
        executable='dpi_comparator',
        parameters=[{
            'reference_dpi': ParameterValue(
                LaunchConfiguration('reference_dpi'), value_type=float),
        }],
        output='screen',
    )
    return LaunchDescription(args + [reader('a'), reader('b'), comparator])
