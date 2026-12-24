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

### mouse_reader: evdev と同じ形式のデータを読む ###
# 名前付きパイプをデバイスファイルの代わりにする
fifo=/tmp/mouse_dpi_checker_fifo
rm -f $fifo
mkfifo $fifo

timeout 20 ros2 topic echo /a/mouse_delta $DELTA --field vector > $log.echo &
echo_pid=$!
ros2 run mouse_dpi_checker mouse_reader --ros-args -r __ns:=/a -p device_path:=$fifo > $log.reader 2>&1 &
reader=$!
sleep 3

# input_event を書き込む(種類, コード, 値)。最後に1秒待ってから閉じる
python3 - $fifo <<'PY'
import struct, sys, time
events = [
    (2, 0, 5), (2, 1, -3), (0, 0, 0),   # REL_X 5, REL_Y -3, SYN_REPORT
    (2, 0, 2), (0, 0, 0),               # REL_X 2
    (1, 272, 1), (0, 0, 0),             # 左ボタンだけ: 出さない
    (2, 8, 1), (0, 0, 0),               # ホイールだけ: 出さない
    (2, 0, 9), (0, 3, 0), (0, 0, 0),    # SYN_DROPPED: この報告は捨てる
    (2, 1, 4), (0, 0, 0),               # REL_Y 4
]
with open(sys.argv[1], 'wb') as f:
    for i, (t, c, v) in enumerate(events):
        f.write(struct.pack('llHHi', 1767225600, i * 1000, t, c, v))
    f.flush()
    time.sleep(1)
PY

wait $reader
[ "$?" = 0 ] || ng "$LINENO"   # データが終わったら正常終了する
grep -q 'ended (no more data)' $log.reader || ng "$LINENO"
kill $echo_pid 2> /dev/null
wait $echo_pid 2> /dev/null

# x と y を「x,y」の形で並べて比べる
out=$(awk '/^x:/ { x = $2 } /^y:/ { print x "," $2 }' $log.echo)
echo "mouse_delta: $(echo $out)"
[ "$out" = "5.0,-3.0
2.0,0.0
0.0,4.0" ] || ng "$LINENO"
rm -f $fifo

### mouse_reader: デバイスを指定しない・見つからないときは原因を出して終了する ###
timeout 10 ros2 run mouse_dpi_checker mouse_reader > $log.param 2>&1
[ "$?" = 1 ] || ng "$LINENO"
grep -q 'set device_name' $log.param || ng "$LINENO"

timeout 10 ros2 run mouse_dpi_checker mouse_reader --ros-args -p device_path:=/dev/input/no_such_device > $log.param 2>&1
[ "$?" = 1 ] || ng "$LINENO"
grep -q 'does not exist' $log.param || ng "$LINENO"

timeout 10 ros2 run mouse_dpi_checker mouse_reader --ros-args -p device_name:=no_such_mouse_xyz > $log.param 2>&1
[ "$?" = 1 ] || ng "$LINENO"
grep -q 'no mouse whose name contains' $log.param || ng "$LINENO"

echo "--- mouse_reader のログ ---"
cat $log.reader

### launch: 2台分のデータを流して、3つのノードがつながることを確かめる ###
fifo_a=/tmp/mouse_dpi_checker_fifo_a
fifo_b=/tmp/mouse_dpi_checker_fifo_b
rm -f $fifo_a $fifo_b
mkfifo $fifo_a $fifo_b

timeout 30 ros2 launch mouse_dpi_checker compare.launch.py \
    path_a:=$fifo_a path_b:=$fifo_b reference_dpi:=800 > $log.launch 2>&1 &
launch=$!
timeout 25 ros2 topic echo /estimated_dpi $FLOAT > $log.echo &
echo_pid=$!
sleep 3

# B は A の2倍動かす。書き終えたあと5秒待ってから閉じる(その間に結果が出る)
python3 - $fifo_a $fifo_b <<'PY'
import struct, sys, time
def report(f, x):
    f.write(struct.pack('llHHi', 1767225600, 0, 2, 0, x))  # REL_X
    f.write(struct.pack('llHHi', 1767225600, 0, 0, 0, 0))  # SYN_REPORT
with open(sys.argv[1], 'wb') as a, open(sys.argv[2], 'wb') as b:
    for _ in range(150):   # 1000 Hz のマウスと同じく 1 ms ごとに報告する
        report(a, 10)
        report(b, 20)
        a.flush()
        b.flush()
        time.sleep(0.001)
    time.sleep(5)
PY

wait $launch   # データが終わると mouse_reader が終わり、launch 全体が止まる
[ "$?" = 0 ] || ng "$LINENO"
kill $echo_pid 2> /dev/null
wait $echo_pid 2> /dev/null
dpi=$(awk '/data:/ { v = $2 } END { print v }' $log.echo)
echo "estimated_dpi (launch): $dpi"
in_range "$dpi" 1590 1610 || ng "$LINENO"
rm -f $fifo_a $fifo_b

### launch: デバイスを指定しないと、原因を出して止まる ###
timeout 20 ros2 launch mouse_dpi_checker compare.launch.py > $log.launch2 2>&1
grep -q 'set device_name' $log.launch2 || ng "$LINENO"

echo "--- launch のログ ---"
cat $log.launch

[ "$res" = 0 ] && echo OK
exit $res
