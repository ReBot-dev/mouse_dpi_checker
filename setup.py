# SPDX-FileCopyrightText: 2026 ReBot <rebot_dev@rebotlab.net>
# SPDX-License-Identifier: BSD-3-Clause

import os
from glob import glob

from setuptools import find_packages, setup

package_name = 'mouse_dpi_checker'

setup(
    name=package_name,
    version='0.1.0',
    packages=find_packages(exclude=['test']),
    data_files=[
        ('share/ament_index/resource_index/packages',
            ['resource/' + package_name]),
        ('share/' + package_name, ['package.xml']),
        (os.path.join('share', package_name, 'launch'), glob('launch/*.launch.py')),
    ],
    install_requires=['setuptools'],
    zip_safe=True,
    maintainer='ReBot',
    maintainer_email='rebot_dev@rebotlab.net',
    description='Measure the DPI difference between two mice moved together',
    license='BSD-3-Clause',
    entry_points={
        'console_scripts': [
            'dpi_comparator = mouse_dpi_checker.dpi_comparator:main',
            'mouse_reader = mouse_dpi_checker.mouse_reader:main',
        ],
    },
)
