#!/bin/bash
# SPDX-FileCopyrightText: 2026 ReBot <rebot_dev@rebotlab.net>
# SPDX-License-Identifier: BSD-3-Clause

dir=~
[ "$1" != "" ] && dir="$1"   # 引数があれば、そこを ros2_ws のある場所にする

cd $dir/ros2_ws
source /opt/ros/jazzy/setup.bash
colcon build --packages-select mouse_dpi_checker
source install/setup.bash

ng () {
    echo ${1}行目のテスト失敗
    res=1
}

res=0
log=/tmp/mouse_dpi_checker
DELTA=geometry_msgs/msg/Vector3Stamped
FLOAT=std_msgs/msg/Float64

# 範囲チェック: in_range 値 下限 上限
in_range () {
    awk -v v="$1" -v lo="$2" -v hi="$3" 'BEGIN { exit !(v != "" && v >= lo && v <= hi) }'
}

# トピックの値を1つ受け取る: echo_once トピック 秒
echo_once () {
    timeout $2 ros2 topic echo --once $1 $FLOAT | awk '/data:/ { print $2 }'
}

### dpi_comparator: B が A の2倍動いたとき ###
ros2 run mouse_dpi_checker dpi_comparator --ros-args -p reference_dpi:=800 > $log.node 2>&1 &
node=$!
sleep 3

ros2 topic pub -r 50 /a/mouse_delta $DELTA "{vector: {x: 10.0, y: 0.0}}" > /dev/null &
pub_a=$!
ros2 topic pub -r 50 /b/mouse_delta $DELTA "{vector: {x: 0.0, y: -20.0}}" > /dev/null &
pub_b=$!
sleep 4

# 2つの pub が動き始めたあとで積算を0に戻し、そこから測る
ros2 service call /reset std_srvs/srv/Trigger > $log.reset
grep -q 'success=True' $log.reset || ng "$LINENO"
sleep 5

ratio=$(echo_once /dpi_ratio 10)
echo "dpi_ratio: $ratio"
in_range "$ratio" 1.9 2.1 || ng "$LINENO"

dpi=$(echo_once /estimated_dpi 10)
echo "estimated_dpi: $dpi"
in_range "$dpi" 1520 1680 || ng "$LINENO"

### /reset のあとは、A が min_distance 動くまで出さない ###
kill $pub_a $pub_b
wait $pub_a $pub_b 2> /dev/null
ros2 service call /reset std_srvs/srv/Trigger > $log.reset
grep -q 'success=True' $log.reset || ng "$LINENO"
out=$(echo_once /dpi_ratio 3 2> /dev/null)   # 何も来ないので timeout で止まる
[ "$out" = "" ] || ng "$LINENO"

### 数でない値は捨てて、動き続ける ###
ros2 topic pub --once /a/mouse_delta $DELTA "{vector: {x: .nan, y: 0.0}}" > /dev/null
sleep 1
kill -0 $node || ng "$LINENO"
grep -q 'not a finite number' $log.node || ng "$LINENO"

### 片方だけ動いているときは警告する ###
ros2 topic pub -r 50 /a/mouse_delta $DELTA "{vector: {x: 10.0, y: 0.0}}" > /dev/null &
pub_a=$!
sleep 4
kill $pub_a
wait $pub_a 2> /dev/null
grep -q 'only mouse a is moving' $log.node || ng "$LINENO"

kill $(cat /proc/$node/task/$node/children)   # ros2 run の中で動いているノード本体を止める
wait $node
[ "$?" = 0 ] || ng "$LINENO"   # 止められたときも正常終了する
grep -q 'Traceback' $log.node && ng "$LINENO"

### おかしなパラメータでは、原因を出して終了する ###
timeout 10 ros2 run mouse_dpi_checker dpi_comparator --ros-args -p window:=-1.0 > $log.param 2>&1
[ "$?" = 1 ] || ng "$LINENO"
grep -q 'window must be greater than 0' $log.param || ng "$LINENO"

timeout 10 ros2 run mouse_dpi_checker dpi_comparator --ros-args -p reference_dpi:=abc > $log.param 2>&1
[ "$?" = 1 ] || ng "$LINENO"
grep -q 'reference_dpi must be a number' $log.param || ng "$LINENO"

echo "--- dpi_comparator のログ ---"
cat $log.node

[ "$res" = 0 ] && echo OK
exit $res
