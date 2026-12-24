# mouse_dpi_checker

[![test](https://github.com/ReBot-dev/mouse_dpi_checker/actions/workflows/test.yml/badge.svg)](https://github.com/ReBot-dev/mouse_dpi_checker/actions/workflows/test.yml)

2 台のマウスをくっつけて一緒に動かし、移動量（カウント数）の比から DPI のズレを調べる ROS 2 パッケージです。
DPI が分かっているマウス A を基準にすると、マウス B の実際の DPI を推定できます。

カタログの DPI と実際の DPI はずれていることがあります。例えば「800 DPI」に設定したマウスが、実際には 1 インチで 760 カウントしか出さない、ということが起こります。
このパッケージは、そのズレを数字で確かめるためのものです。

## 仕組み

```
マウス A ─ mouse_reader (/a) ─ /a/mouse_delta ─┐
                                              ├─ dpi_comparator ─ /dpi_ratio
マウス B ─ mouse_reader (/b) ─ /b/mouse_delta ─┘                  └ /estimated_dpi
```

1. `mouse_reader` が Linux の入力デバイス（`/dev/input/eventN`）からマウスの移動量を読み、トピックに流します。
2. `dpi_comparator` が 2 台の移動量を短い時間（既定 0.05 秒）ごとに足し合わせ、それぞれの移動距離を積算します。
3. A が一定の距離（既定 1000 カウント）を動いたら、距離の比 B / A を出します。A の DPI を与えると、B の推定 DPI（A の DPI × 比）も出します。

移動量を細かい時間で区切って距離にするので、2 台の向きが少しずれて固定されていても、比には影響しません。

## ノード

### mouse_reader

1 台のマウスの移動量を読んで流します。名前空間（`/a`、`/b`）を変えて 2 つ起動します。

| 種類 | 名前 | 型 | 内容 |
|---|---|---|---|
| publish | `mouse_delta` | `geometry_msgs/msg/Vector3Stamped` | 1 回の報告での移動量。`vector.x`、`vector.y` がカウント数（`z` は 0）。`header.stamp` は報告の時刻、`header.frame_id` はデバイスファイル |

| パラメータ | 型 | 既定値 | 内容 |
|---|---|---|---|
| `device_name` | string | `""` | マウスの名前の一部（大文字と小文字は区別しない） |
| `device_path` | string | `""` | デバイスファイル（例 `/dev/input/event5`）。`device_name` より優先 |

- `device_name` に当てはまるマウスが無いとき、または複数あるときは、見つかったマウスの一覧を表示して止まります。
- デバイスを読む権限が無いとき、途中でマウスが抜かれたときも、原因を表示して止まります（終了コード 1）。

### dpi_comparator

2 台の移動量を比べます。

| 種類 | 名前 | 型 | 内容 |
|---|---|---|---|
| subscribe | `a/mouse_delta` | `geometry_msgs/msg/Vector3Stamped` | 基準のマウス A の移動量 |
| subscribe | `b/mouse_delta` | `geometry_msgs/msg/Vector3Stamped` | 比べるマウス B の移動量 |
| publish | `dpi_ratio` | `std_msgs/msg/Float64` | 移動距離の比 B / A |
| publish | `estimated_dpi` | `std_msgs/msg/Float64` | B の推定 DPI（`reference_dpi` × 比）。`reference_dpi` が 0 のときは出さない |
| service | `reset` | `std_srvs/srv/Trigger` | 積算した距離を 0 に戻す |

| パラメータ | 型 | 既定値 | 内容 |
|---|---|---|---|
| `reference_dpi` | double | `0.0` | マウス A の DPI。0 なら DPI の推定はしない |
| `window` | double | `0.05` | 移動量を足し合わせる時間 [s] |
| `min_distance` | double | `1000.0` | A がこの距離 [カウント] を動くまでは結果を出さない |
| `publish_rate` | double | `2.0` | 結果を出す頻度 [Hz] |

- 片方のマウスだけが動いているときは、固定やデバイスの指定を確かめるよう警告します。
- 値が NaN や無限大のメッセージは捨て、警告を出します。
- パラメータが範囲外（`window` が 0 以下など）のときは、理由を表示して止まります（終了コード 1）。

## 動作環境

- Ubuntu 24.04 LTS
- ROS 2 Jazzy

GitHub Actions で、`ros:jazzy` コンテナ（Ubuntu 24.04）を使ってテストしています。

## インストール

```bash
$ cd ~/ros2_ws/src
$ git clone https://github.com/ReBot-dev/mouse_dpi_checker.git
$ cd ~/ros2_ws
$ colcon build --packages-select mouse_dpi_checker
$ source install/setup.bash
```

### 入力デバイスを読む権限

`/dev/input/eventN` は、root か `input` グループのユーザーしか読めません。自分を `input` グループに入れ、ログインし直してください。

```bash
$ sudo usermod -aG input $USER
```

## 使い方

### 1. マウスを固定する

2 台のマウスを、テープなどで並べて固定します。一緒に動かしたときに、2 台の間がずれないようにしてください。

### 2. マウスの名前を調べる

`mouse_reader` は、指定した名前に当てはまるマウスが無いとき、つながっているマウスの一覧を出して止まります。これを使って名前を調べます（下の例の `realforce` は、つながっていないマウスの名前）。

```bash
$ ros2 run mouse_dpi_checker mouse_reader --ros-args -p device_name:=realforce
mouse_reader: no mouse whose name contains "realforce". Mice found:
  /dev/input/event21: libvirtualhid Mouse
  /dev/input/event4: TPPS/2 Elan TrackPoint
  /dev/input/event5: GXTP5100:00 27C6:01E0 Mouse
```

同じ機種を 2 台使うときは名前で区別できないので、`path_a`、`path_b` でデバイスファイルを指定してください。

### 3. 起動する

```bash
$ ros2 launch mouse_dpi_checker compare.launch.py name_a:=<A の名前の一部> name_b:=<B の名前の一部> reference_dpi:=800
```

| 引数 | 既定値 | 内容 |
|---|---|---|
| `name_a` / `path_a` | `""` | マウス A の名前の一部／デバイスファイル |
| `name_b` / `path_b` | `""` | マウス B の名前の一部／デバイスファイル |
| `reference_dpi` | `0` | マウス A の DPI |

どちらかの `mouse_reader` が止まったときは（指定の間違い、抜けたなど）、全体が止まります。

### 4. 結果を見る

別の端末で、マウスを大きく何往復か動かしてから結果を見ます。

```bash
$ ros2 topic echo /estimated_dpi
data: 1600.0
---
```

測り直すときは、積算した距離を 0 に戻します。

```bash
$ ros2 service call /reset std_srvs/srv/Trigger
requester: making request: std_srvs.srv.Trigger_Request()

response:
std_srvs.srv.Trigger_Response(success=True, message='cleared the accumulated distance of both mice')
```

### マウスなしで試す

`ros2 topic pub` で移動量を流すと、マウスなしで `dpi_comparator` を試せます。A に 10、B に 20 を流すと、比は 2.0、推定 DPI は 800 × 2 = 1600 になります。

```bash
$ ros2 run mouse_dpi_checker dpi_comparator --ros-args -p reference_dpi:=800
```

別の端末で:

```bash
$ ros2 topic pub -r 50 /a/mouse_delta geometry_msgs/msg/Vector3Stamped "{vector: {x: 10.0}}"
```

```bash
$ ros2 topic pub -r 50 /b/mouse_delta geometry_msgs/msg/Vector3Stamped "{vector: {x: 20.0}}"
```

```bash
$ ros2 topic echo /dpi_ratio --once
data: 2.0
---
$ ros2 topic echo /estimated_dpi --once
data: 1600.0
---
```

## 注意

- 動かす距離が短いと、センサーの読み取りの誤差が比に大きく効きます。大きく、何往復も動かしてください。
- マウスを持ち上げている間や、机の上で滑らない面では、センサーが移動を正しく読めません。
- マウスの加速の設定は、このパッケージには関係ありません（OS が加速を掛ける前の値を読んでいます）。

## テスト

`test/test.bash` で、ノードを起動してトピックとサービスでやりとりを確かめています。マウスの代わりに名前付きパイプへ入力イベントを書き込み、`mouse_reader` から `dpi_comparator` までを通しで確かめます。

```bash
$ bash ~/ros2_ws/src/mouse_dpi_checker/test/test.bash
```

## ライセンス

- このソフトウェアパッケージは、3 条項 BSD ライセンスの下、再頒布および使用が許可されます。
- © 2026 ReBot
